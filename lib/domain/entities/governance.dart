/// Governance & Result Processing entities:
/// AuditEntry, RevaluationRecord, GraceRule, DualEntryMismatch.

class AuditEntry {
  final String id;
  final String sessionId;
  final String registerNumber;
  final String subjectCode;
  final String fieldName;
  final String oldValue;
  final String newValue;
  final String changedByUserId;
  final String changedByUserName;
  final String changedByRole;
  final String reason;
  final DateTime timestamp;

  const AuditEntry({
    required this.id,
    required this.sessionId,
    required this.registerNumber,
    required this.subjectCode,
    required this.fieldName,
    required this.oldValue,
    required this.newValue,
    required this.changedByUserId,
    required this.changedByUserName,
    required this.changedByRole,
    required this.reason,
    required this.timestamp,
  });
}

class RevaluationRecord {
  final String id;
  final String registerNumber;
  final String studentName;
  final String subjectCode;
  final String subjectName;
  final double oldMark;
  final double newMark;
  final String reason;
  final String reviewedBy;
  final DateTime reviewedAt;

  const RevaluationRecord({
    required this.id,
    required this.registerNumber,
    required this.studentName,
    required this.subjectCode,
    required this.subjectName,
    required this.oldMark,
    required this.newMark,
    required this.reason,
    required this.reviewedBy,
    required this.reviewedAt,
  });

  double get delta => newMark - oldMark;
}

class GraceRule {
  final String id;
  final String institutionId;
  final String name;
  final double passMark;
  final double maxGracePerSubject;
  final double maxTotalGracePerSemester;
  final double moderationBoostPercent;
  final bool applyOnlyIfPassingAllSubjects;

  const GraceRule({
    required this.id,
    this.institutionId = 'INST-001',
    required this.name,
    this.passMark = 40.0,
    this.maxGracePerSubject = 5.0,
    this.maxTotalGracePerSemester = 10.0,
    this.moderationBoostPercent = 0.0,
    this.applyOnlyIfPassingAllSubjects = false,
  });

  GraceRule copyWith({
    String? name,
    double? passMark,
    double? maxGracePerSubject,
    double? maxTotalGracePerSemester,
    double? moderationBoostPercent,
    bool? applyOnlyIfPassingAllSubjects,
  }) {
    return GraceRule(
      id: id,
      institutionId: institutionId,
      name: name ?? this.name,
      passMark: passMark ?? this.passMark,
      maxGracePerSubject: maxGracePerSubject ?? this.maxGracePerSubject,
      maxTotalGracePerSemester:
          maxTotalGracePerSemester ?? this.maxTotalGracePerSemester,
      moderationBoostPercent:
          moderationBoostPercent ?? this.moderationBoostPercent,
      applyOnlyIfPassingAllSubjects:
          applyOnlyIfPassingAllSubjects ?? this.applyOnlyIfPassingAllSubjects,
    );
  }
}

class DualEntryMismatch {
  final String registerNumber;
  final String studentName;
  final String firstStaffName;
  final String firstValue;
  final String secondStaffName;
  final String secondValue;
  final bool resolved;

  const DualEntryMismatch({
    required this.registerNumber,
    required this.studentName,
    required this.firstStaffName,
    required this.firstValue,
    required this.secondStaffName,
    required this.secondValue,
    this.resolved = false,
  });
}
