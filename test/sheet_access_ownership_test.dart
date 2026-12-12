import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/sheet_access_service.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/user.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ownerStaff = User(
    id: 'USR-STAFF-01',
    name: 'Dr. Kavitha S',
    email: 'kavitha@college.edu.in',
    role: Role.staff,
    department: 'CSE',
  );
  const otherStaff = User(
    id: 'USR-STAFF-02',
    name: 'Prof. Arun M',
    email: 'arun@college.edu.in',
    role: Role.staff,
    department: 'CSE',
  );
  const hodUser = User(
    id: 'USR-HOD-01',
    name: 'Dr. Ramesh HOD',
    email: 'hod.cse@college.edu.in',
    role: Role.hod,
    department: 'CSE',
  );

  test('SheetAccessPolicy enforces Edit, View Only, and Restricted rules', () async {
    final service = SheetAccessService(AuthSecurityService());
    final policy = await service.getOrCreatePolicy(
      sheetKey: 'local:cs301_marks.xlsx',
      sheetLabel: 'CS301_EndSem_Marks.xlsx',
      currentUser: ownerStaff,
    );

    expect(policy.accessMode, SheetAccessMode.edit);
    expect(policy.canEdit(ownerStaff), isTrue);
    expect(policy.canEdit(otherStaff), isTrue);

    // Switch to View Only -> blocks everyone from editing
    final viewOnly = await service.updateAccessMode(
      current: policy,
      newMode: SheetAccessMode.viewOnly,
      actor: ownerStaff,
    );
    expect(viewOnly.canEdit(ownerStaff), isFalse);
    expect(viewOnly.canEdit(otherStaff), isFalse);
    expect(viewOnly.canEdit(hodUser), isFalse);
    expect(viewOnly.canManagePolicy(ownerStaff), isTrue);
    expect(viewOnly.canManagePolicy(otherStaff), isFalse);

    // Switch to Restricted -> allows owner, HOD, and listed editor email only
    final restricted = await service.updateAccessMode(
      current: viewOnly,
      newMode: SheetAccessMode.restricted,
      actor: ownerStaff,
      allowedEditorEmails: ['approved@college.edu.in'],
    );
    expect(restricted.canEdit(ownerStaff), isTrue);
    expect(restricted.canEdit(hodUser), isTrue);
    expect(restricted.canEdit(otherStaff), isFalse);

    const approvedStaff = User(
      id: 'USR-STAFF-03',
      name: 'Approved Editor',
      email: 'approved@college.edu.in',
      role: Role.staff,
      department: 'CSE',
    );
    expect(restricted.canEdit(approvedStaff), isTrue);

    // Unauthorized staff cannot change access or transfer ownership
    await expectLater(
      service.transferOwnership(
        current: restricted,
        actor: otherStaff,
        newOwnerName: 'Other',
        newOwnerEmail: 'other@college.edu.in',
        newOwnerRole: Role.staff,
      ),
      throwsStateError,
    );

    // Owner transfers ownership to HOD
    final transferred = await service.transferOwnership(
      current: restricted,
      actor: ownerStaff,
      newOwnerName: hodUser.name,
      newOwnerEmail: hodUser.email,
      newOwnerRole: Role.hod,
    );
    expect(transferred.ownerName, hodUser.name);
    expect(transferred.ownerEmail, hodUser.email);
    expect(transferred.ownerRole, Role.hod);
    expect(transferred.canManagePolicy(ownerStaff), isFalse);
    expect(transferred.canManagePolicy(hodUser), isTrue);

    // Persisted reload check
    final reloaded = await service.loadAllPolicies();
    expect(reloaded['local:cs301_marks.xlsx']?.ownerEmail, hodUser.email);
  });
}
