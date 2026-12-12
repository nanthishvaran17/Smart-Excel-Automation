import 'user.dart';

// Governance & Result Processing entities:
// AuditEntry, RevaluationRecord, GraceRule, DualEntryMismatch, SheetAccessPolicy.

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

enum SheetAccessMode {
  edit,
  viewOnly,
  restricted;

  String get label {
    switch (this) {
      case SheetAccessMode.edit:
        return 'Edit Access';
      case SheetAccessMode.viewOnly:
        return 'View Only';
      case SheetAccessMode.restricted:
        return 'Restricted';
    }
  }

  String get description {
    switch (this) {
      case SheetAccessMode.edit:
        return 'Allowed staff can scan, edit cells, and save marks to Excel.';
      case SheetAccessMode.viewOnly:
        return 'Read-only lock: everyone can view marks, no edits or saves allowed.';
      case SheetAccessMode.restricted:
        return 'Locked to Owner, HOD, Exam Cell, and approved editor emails only.';
    }
  }
}

class SheetAccessPolicy {
  final String sheetKey;
  final String sheetLabel;
  final SheetAccessMode accessMode;
  final String ownerId;
  final String ownerName;
  final String ownerEmail;
  final Role ownerRole;
  final List<String> allowedEditorEmails;
  final DateTime updatedAt;

  const SheetAccessPolicy({
    required this.sheetKey,
    required this.sheetLabel,
    this.accessMode = SheetAccessMode.edit,
    required this.ownerId,
    required this.ownerName,
    required this.ownerEmail,
    this.ownerRole = Role.staff,
    this.allowedEditorEmails = const [],
    required this.updatedAt,
  });

  bool isOwner(User? user) {
    if (user == null) return false;
    final userEmail = user.email.trim().toLowerCase();
    final ownEmail = ownerEmail.trim().toLowerCase();
    return user.id == ownerId || (ownEmail.isNotEmpty && userEmail == ownEmail);
  }

  bool canEdit(User? user) {
    switch (accessMode) {
      case SheetAccessMode.edit:
        return true;
      case SheetAccessMode.viewOnly:
        return false;
      case SheetAccessMode.restricted:
        if (user == null) return false;
        if (isOwner(user)) return true;
        if (user.role == Role.hod || user.role == Role.examCell) return true;
        final email = user.email.trim().toLowerCase();
        return allowedEditorEmails.any(
          (e) => e.trim().toLowerCase() == email,
        );
    }
  }

  bool canManagePolicy(User? user) {
    if (user == null) return false;
    return isOwner(user) || user.role == Role.hod || user.role == Role.examCell;
  }

  String editDeniedReason(User? user) {
    if (accessMode == SheetAccessMode.viewOnly) {
      return 'Sheet is View Only (Owner: $ownerName). Switch to Edit Access to save changes.';
    }
    if (accessMode == SheetAccessMode.restricted && !canEdit(user)) {
      return 'Restricted sheet owned by $ownerName ($ownerEmail). Only Owner, HOD, Exam Cell, or approved editors can edit.';
    }
    return '';
  }

  SheetAccessPolicy copyWith({
    String? sheetLabel,
    SheetAccessMode? accessMode,
    String? ownerId,
    String? ownerName,
    String? ownerEmail,
    Role? ownerRole,
    List<String>? allowedEditorEmails,
    DateTime? updatedAt,
  }) {
    return SheetAccessPolicy(
      sheetKey: sheetKey,
      sheetLabel: sheetLabel ?? this.sheetLabel,
      accessMode: accessMode ?? this.accessMode,
      ownerId: ownerId ?? this.ownerId,
      ownerName: ownerName ?? this.ownerName,
      ownerEmail: ownerEmail ?? this.ownerEmail,
      ownerRole: ownerRole ?? this.ownerRole,
      allowedEditorEmails: allowedEditorEmails ?? this.allowedEditorEmails,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'sheetKey': sheetKey,
        'sheetLabel': sheetLabel,
        'accessMode': accessMode.name,
        'ownerId': ownerId,
        'ownerName': ownerName,
        'ownerEmail': ownerEmail,
        'ownerRole': ownerRole.name,
        'allowedEditorEmails': allowedEditorEmails,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory SheetAccessPolicy.fromJson(Map<String, dynamic> json) {
    return SheetAccessPolicy(
      sheetKey: json['sheetKey'] as String,
      sheetLabel: (json['sheetLabel'] as String?) ?? 'Workbook',
      accessMode: SheetAccessMode.values.byName(
        (json['accessMode'] as String?) ?? 'edit',
      ),
      ownerId: (json['ownerId'] as String?) ?? 'USR-STAFF-01',
      ownerName: (json['ownerName'] as String?) ?? 'Sheet Owner',
      ownerEmail: (json['ownerEmail'] as String?) ?? 'staff@college.edu.in',
      ownerRole: Role.values.byName((json['ownerRole'] as String?) ?? 'staff'),
      allowedEditorEmails: ((json['allowedEditorEmails'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }
}
