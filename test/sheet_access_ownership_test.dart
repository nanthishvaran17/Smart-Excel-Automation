import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/sheet_access_service.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/user.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ownerUser = User(
    id: 'USR-OWNER-01',
    name: 'Nanthish',
    email: 'owner@gmail.com',
    role: Role.owner,
  );
  const collaborator = User(
    id: 'USR-MEM-02',
    name: 'Arun M',
    email: 'arun@gmail.com',
    role: Role.member,
  );

  test('SheetAccessPolicy enforces Edit, View Only, and Restricted rules', () async {
    final service = SheetAccessService(AuthSecurityService());
    final policy = await service.getOrCreatePolicy(
      sheetKey: 'local:expenses.xlsx',
      sheetLabel: 'Expenses_2026.xlsx',
      currentUser: ownerUser,
    );

    expect(policy.accessMode, SheetAccessMode.edit);
    expect(policy.canEdit(ownerUser), isTrue);
    expect(policy.canEdit(collaborator), isTrue);

    final viewOnly = await service.updateAccessMode(
      current: policy,
      newMode: SheetAccessMode.viewOnly,
      actor: ownerUser,
    );
    expect(viewOnly.canEdit(ownerUser), isFalse);
    expect(viewOnly.canEdit(collaborator), isFalse);
    expect(viewOnly.canManagePolicy(ownerUser), isTrue);
    expect(viewOnly.canManagePolicy(collaborator), isFalse);

    final restricted = await service.updateAccessMode(
      current: viewOnly,
      newMode: SheetAccessMode.restricted,
      actor: ownerUser,
      allowedEditorEmails: ['approved@gmail.com'],
    );
    expect(restricted.canEdit(ownerUser), isTrue);
    expect(restricted.canEdit(collaborator), isFalse);

    const approvedUser = User(
      id: 'USR-MEM-03',
      name: 'Approved Editor',
      email: 'approved@gmail.com',
      role: Role.member,
    );
    expect(restricted.canEdit(approvedUser), isTrue);

    await expectLater(
      service.transferOwnership(
        current: restricted,
        actor: collaborator,
        newOwnerName: 'Other',
        newOwnerEmail: 'other@gmail.com',
      ),
      throwsStateError,
    );

    final transferred = await service.transferOwnership(
      current: restricted,
      actor: ownerUser,
      newOwnerName: approvedUser.name,
      newOwnerEmail: approvedUser.email,
    );
    expect(transferred.ownerName, approvedUser.name);
    expect(transferred.ownerEmail, approvedUser.email);
    expect(transferred.canManagePolicy(ownerUser), isFalse);
    expect(transferred.canManagePolicy(approvedUser), isTrue);

    final reloaded = await service.loadAllPolicies();
    expect(reloaded['local:expenses.xlsx']?.ownerEmail, approvedUser.email);
  });

  test('Local device owner and matching Google account can unlock View Only sheets',
      () async {
    final service = SheetAccessService(AuthSecurityService());
    final localPolicy = await service.getOrCreatePolicy(
      sheetKey: 'local:offline_sheet.xlsx',
      sheetLabel: 'Offline_Sheet.xlsx',
      currentUser: null,
      fallbackOwnerEmail: 'nanth@gmail.com',
      defaultMode: SheetAccessMode.viewOnly,
    );

    expect(localPolicy.ownerId, 'USR-LOCAL-01');
    expect(localPolicy.canManagePolicy(null), isTrue);
    expect(
      localPolicy.canManagePolicy(null, activeGoogleEmail: 'nanth@gmail.com'),
      isTrue,
    );
    expect(localPolicy.canManagePolicy(collaborator), isFalse);
    expect(localPolicy.canManagePolicy(ownerUser), isTrue);

    final unlocked = await service.updateAccessMode(
      current: localPolicy,
      newMode: SheetAccessMode.edit,
      actor: null,
      activeGoogleEmail: 'nanth@gmail.com',
    );
    expect(unlocked.accessMode, SheetAccessMode.edit);
    expect(unlocked.canEdit(null), isTrue);
  });
}
