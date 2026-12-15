import 'dart:convert';

import 'package:path/path.dart' as p;

import '../../domain/entities/governance.dart';
import '../../domain/entities/user.dart';
import 'auth_security_service.dart';

/// Manages per-workbook access permissions (Edit, View Only, Restricted)
/// and ownership assignment / transfer with persistent storage.
class SheetAccessService {
  final AuthSecurityService _securityService;

  SheetAccessService(this._securityService);

  /// Derives a canonical policy key for a local `.xlsx` path or Google Sheet ID.
  static String policyKeyFor({
    required String excelFilePath,
    String? googleSpreadsheetId,
  }) {
    if (googleSpreadsheetId != null && googleSpreadsheetId.trim().isNotEmpty) {
      return 'gsheet:${googleSpreadsheetId.trim()}';
    }
    return 'local:${p.basename(excelFilePath).trim().toLowerCase()}';
  }

  Future<Map<String, SheetAccessPolicy>> loadAllPolicies() async {
    final raw = await _securityService.readSheetAccessPoliciesJson();
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map(
        (key, value) => MapEntry(
          key,
          SheetAccessPolicy.fromJson(value as Map<String, dynamic>),
        ),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveAllPolicies(Map<String, SheetAccessPolicy> policies) async {
    final encoded = jsonEncode(
      policies.map((k, v) => MapEntry(k, v.toJson())),
    );
    await _securityService.saveSheetAccessPoliciesJson(encoded);
  }

  Future<SheetAccessPolicy> getOrCreatePolicy({
    required String sheetKey,
    required String sheetLabel,
    User? currentUser,
    String? fallbackOwnerEmail,
    SheetAccessMode defaultMode = SheetAccessMode.edit,
  }) async {
    final all = await loadAllPolicies();
    final existing = all[sheetKey];
    if (existing != null) return existing;

    final ownerEmail = (fallbackOwnerEmail != null &&
            fallbackOwnerEmail.trim().isNotEmpty)
        ? fallbackOwnerEmail.trim()
        : (currentUser?.email ?? 'owner@gmail.com');

    final created = SheetAccessPolicy(
      sheetKey: sheetKey,
      sheetLabel: sheetLabel,
      accessMode: defaultMode,
      ownerId: currentUser?.id ?? 'USR-LOCAL-01',
      ownerName: currentUser?.name ?? 'Sheet Owner',
      ownerEmail: ownerEmail,
      ownerRole: currentUser?.role ?? Role.owner,
      updatedAt: DateTime.now(),
    );
    all[sheetKey] = created;
    await _saveAllPolicies(all);
    return created;
  }

  Future<SheetAccessPolicy> savePolicy(SheetAccessPolicy policy) async {
    final all = await loadAllPolicies();
    final updated = policy.copyWith(updatedAt: DateTime.now());
    all[policy.sheetKey] = updated;
    await _saveAllPolicies(all);
    return updated;
  }

  Future<SheetAccessPolicy> updateAccessMode({
    required SheetAccessPolicy current,
    required SheetAccessMode newMode,
    required User? actor,
    List<String>? allowedEditorEmails,
    String? activeGoogleEmail,
  }) async {
    if (!current.canManagePolicy(actor, activeGoogleEmail: activeGoogleEmail)) {
      throw StateError(
        'Only the sheet owner (${current.ownerName}) can change sheet access.',
      );
    }
    return savePolicy(
      current.copyWith(
        accessMode: newMode,
        allowedEditorEmails: allowedEditorEmails ?? current.allowedEditorEmails,
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<SheetAccessPolicy> transferOwnership({
    required SheetAccessPolicy current,
    required User? actor,
    required String newOwnerName,
    required String newOwnerEmail,
    Role newOwnerRole = Role.owner,
    String? activeGoogleEmail,
  }) async {
    if (!current.canManagePolicy(actor, activeGoogleEmail: activeGoogleEmail)) {
      throw StateError(
        'Only the sheet owner (${current.ownerName}) can transfer ownership.',
      );
    }
    final cleanName = newOwnerName.trim();
    final cleanEmail = newOwnerEmail.trim();
    if (cleanName.isEmpty || cleanEmail.isEmpty) {
      throw ArgumentError('New owner name and email are required.');
    }
    return savePolicy(
      current.copyWith(
        ownerId: 'OWN-${cleanEmail.toLowerCase()}',
        ownerName: cleanName,
        ownerEmail: cleanEmail,
        ownerRole: newOwnerRole,
        updatedAt: DateTime.now(),
      ),
    );
  }
}
