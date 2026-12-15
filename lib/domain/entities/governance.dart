import 'user.dart';

/// Workbook edit audit trail and sheet access/ownership rules.

class AuditEntry {
  final String id;
  final String sessionId;
  final String recordKey;
  final String fieldName;
  final String oldValue;
  final String newValue;
  final String changedByUserId;
  final String changedByUserName;
  final String reason;
  final DateTime timestamp;

  const AuditEntry({
    required this.id,
    required this.sessionId,
    required this.recordKey,
    required this.fieldName,
    required this.oldValue,
    required this.newValue,
    required this.changedByUserId,
    required this.changedByUserName,
    required this.reason,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'sessionId': sessionId,
        'recordKey': recordKey,
        'fieldName': fieldName,
        'oldValue': oldValue,
        'newValue': newValue,
        'changedByUserId': changedByUserId,
        'changedByUserName': changedByUserName,
        'reason': reason,
        'timestamp': timestamp.toIso8601String(),
      };

  factory AuditEntry.fromJson(Map<String, dynamic> json) => AuditEntry(
        id: (json['id'] as String?) ?? '',
        sessionId: (json['sessionId'] as String?) ?? '',
        recordKey: (json['recordKey'] as String?) ?? '',
        fieldName: (json['fieldName'] as String?) ?? '',
        oldValue: (json['oldValue'] as String?) ?? '',
        newValue: (json['newValue'] as String?) ?? '',
        changedByUserId: (json['changedByUserId'] as String?) ?? '',
        changedByUserName: (json['changedByUserName'] as String?) ?? '',
        reason: (json['reason'] as String?) ?? '',
        timestamp: DateTime.tryParse((json['timestamp'] as String?) ?? '') ??
            DateTime.now(),
      );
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
        return 'Allowed users can scan, edit cells, and save rows into the sheet.';
      case SheetAccessMode.viewOnly:
        return 'Read-only lock: everyone can view entries, no edits or saves allowed.';
      case SheetAccessMode.restricted:
        return 'Locked to the Sheet Owner and approved collaborator emails only.';
    }
  }

  static SheetAccessMode fromName(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final v in values) {
      if (v.name.toLowerCase() == clean) return v;
    }
    return SheetAccessMode.edit;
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
    this.ownerRole = Role.owner,
    this.allowedEditorEmails = const [],
    required this.updatedAt,
  });

  bool isOwner(User? user, {String? activeGoogleEmail}) {
    final ownEmail = ownerEmail.trim().toLowerCase();
    final gEmail = (activeGoogleEmail ?? '').trim().toLowerCase();
    if (gEmail.isNotEmpty && ownEmail.isNotEmpty && gEmail == ownEmail) {
      return true;
    }
    if (user == null) {
      return ownerId == 'USR-LOCAL-01';
    }
    if (ownerId == 'USR-LOCAL-01' && user.role == Role.owner) {
      return true;
    }
    final userEmail = user.email.trim().toLowerCase();
    return user.id == ownerId || (ownEmail.isNotEmpty && userEmail == ownEmail);
  }

  bool canEdit(User? user, {String? activeGoogleEmail}) {
    switch (accessMode) {
      case SheetAccessMode.edit:
        return true;
      case SheetAccessMode.viewOnly:
        return false;
      case SheetAccessMode.restricted:
        if (isOwner(user, activeGoogleEmail: activeGoogleEmail)) return true;
        final candidates = <String>[
          if (user != null && user.email.trim().isNotEmpty)
            user.email.trim().toLowerCase(),
          if (activeGoogleEmail != null && activeGoogleEmail.trim().isNotEmpty)
            activeGoogleEmail.trim().toLowerCase(),
        ];
        if (candidates.isEmpty) return false;
        return allowedEditorEmails.any(
          (e) => candidates.contains(e.trim().toLowerCase()),
        );
    }
  }

  bool canManagePolicy(User? user, {String? activeGoogleEmail}) {
    return isOwner(user, activeGoogleEmail: activeGoogleEmail);
  }

  String editDeniedReason(User? user, {String? activeGoogleEmail}) {
    if (accessMode == SheetAccessMode.viewOnly) {
      return 'Sheet is View Only (Owner: $ownerName). Switch to Edit Access to save changes.';
    }
    if (accessMode == SheetAccessMode.restricted &&
        !canEdit(user, activeGoogleEmail: activeGoogleEmail)) {
      return 'Restricted sheet owned by $ownerName ($ownerEmail). Only the Owner or approved editors can edit.';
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
    final rawRole = (json['ownerRole'] as String?) ?? 'owner';
    return SheetAccessPolicy(
      sheetKey: json['sheetKey'] as String,
      sheetLabel: (json['sheetLabel'] as String?) ?? 'Workbook',
      accessMode: SheetAccessMode.values.byName(
        (json['accessMode'] as String?) ?? 'edit',
      ),
      ownerId: (json['ownerId'] as String?) ?? 'USR-LOCAL-01',
      ownerName: (json['ownerName'] as String?) ?? 'Sheet Owner',
      ownerEmail: (json['ownerEmail'] as String?) ?? 'user@gmail.com',
      ownerRole: rawRole == 'owner' ? Role.owner : Role.member,
      allowedEditorEmails: ((json['allowedEditorEmails'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }
}
