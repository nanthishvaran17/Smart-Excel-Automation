/// User roles and role-based permissions for Smart Mark Scan.
enum Role {
  staff,
  hod,
  examCell;

  String get displayName {
    switch (this) {
      case Role.staff:
        return 'Staff';
      case Role.hod:
        return 'HOD';
      case Role.examCell:
        return 'Exam Cell';
    }
  }

  String get displayNameTamil {
    switch (this) {
      case Role.staff:
        return 'ஆசிரியர்';
      case Role.hod:
        return 'துறைத் தலைவர்';
      case Role.examCell:
        return 'தேர்வுப் பிரிவு';
    }
  }

  RolePermissions get permissions {
    switch (this) {
      case Role.staff:
        return const RolePermissions(
          canScan: true,
          canEditOwnMarks: true,
          canApproveResults: false,
          canConfigureGraceRules: false,
          canViewAuditLog: true,
          canExportOfficialPdf: false,
          canPerformRevaluation: false,
        );
      case Role.hod:
        return const RolePermissions(
          canScan: true,
          canEditOwnMarks: true,
          canApproveResults: true,
          canConfigureGraceRules: true,
          canViewAuditLog: true,
          canExportOfficialPdf: true,
          canPerformRevaluation: true,
        );
      case Role.examCell:
        return const RolePermissions(
          canScan: true,
          canEditOwnMarks: true,
          canApproveResults: true,
          canConfigureGraceRules: true,
          canViewAuditLog: true,
          canExportOfficialPdf: true,
          canPerformRevaluation: true,
        );
    }
  }
}

class RolePermissions {
  final bool canScan;
  final bool canEditOwnMarks;
  final bool canApproveResults;
  final bool canConfigureGraceRules;
  final bool canViewAuditLog;
  final bool canExportOfficialPdf;
  final bool canPerformRevaluation;

  const RolePermissions({
    required this.canScan,
    required this.canEditOwnMarks,
    required this.canApproveResults,
    required this.canConfigureGraceRules,
    required this.canViewAuditLog,
    required this.canExportOfficialPdf,
    required this.canPerformRevaluation,
  });
}

class User {
  final String id;
  final String name;
  final String email;
  final Role role;
  final String department;
  final String institutionId;
  final bool biometricEnabled;

  const User({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    required this.department,
    this.institutionId = 'INST-001',
    this.biometricEnabled = false,
  });

  User copyWith({
    String? id,
    String? name,
    String? email,
    Role? role,
    String? department,
    String? institutionId,
    bool? biometricEnabled,
  }) {
    return User(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      role: role ?? this.role,
      department: department ?? this.department,
      institutionId: institutionId ?? this.institutionId,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role.name,
        'department': department,
        'institutionId': institutionId,
        'biometricEnabled': biometricEnabled,
      };

  factory User.fromJson(Map<String, dynamic> json) => User(
        id: json['id'] as String,
        name: json['name'] as String,
        email: json['email'] as String,
        role: Role.values.byName(json['role'] as String),
        department: json['department'] as String,
        institutionId: (json['institutionId'] as String?) ?? 'INST-001',
        biometricEnabled: (json['biometricEnabled'] as bool?) ?? false,
      );
}
