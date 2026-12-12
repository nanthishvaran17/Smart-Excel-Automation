import '../entities/academic.dart';
import '../entities/governance.dart';
import '../entities/reports.dart';
import '../entities/scanning.dart';
import '../entities/templates.dart';
import '../entities/user.dart';

/// Repository contracts (Domain layer) implemented by Data layer.
abstract class LocalStorageRepository {
  Future<void> initialize();

  // Academic master data
  Future<List<Subject>> getSubjects();
  Future<List<Exam>> getExams();
  Future<List<Student>> getStudents();
  Future<void> upsertStudents(List<Student> students);
  Future<Student?> findStudentByRegisterNumber(String registerNumber);

  // Sessions & results
  Future<List<ScanSession>> getSessions();
  Future<void> saveSession(ScanSession session);
  Future<List<ScanResult>> getResultsForSession(String sessionId);
  Future<List<ScanResult>> searchResults(String query);
  Future<void> saveScanResult(ScanResult result);
  Future<void> deleteScanResult(String resultId);

  // Templates
  Future<List<AreaTemplate>> getAreaTemplates();
  Future<void> saveAreaTemplate(AreaTemplate template);
  Future<void> deleteAreaTemplate(String id);
  Future<List<TableTemplate>> getTableTemplates();
  Future<void> saveTableTemplate(TableTemplate template);

  // Governance & Audit
  Future<List<AuditEntry>> getAuditEntries();
  Future<void> addAuditEntry(AuditEntry entry);
  Future<List<RevaluationRecord>> getRevaluationRecords();
  Future<void> saveRevaluationRecord(RevaluationRecord record);
  Future<GraceRule> getGraceRule();
  Future<void> saveGraceRule(GraceRule rule);

  // Handwriting corrections (staff personalization)
  Future<Map<String, String>> getHandwritingCorrections(String staffId);
  Future<void> recordHandwritingCorrection({
    required String staffId,
    required String rawOcr,
    required String correctedValue,
  });

  // Notifications
  Future<List<AppNotification>> getNotifications();
  Future<void> addNotification(AppNotification notification);
  Future<void> markAllNotificationsRead();

  // Multi-institution tenancy
  Future<List<InstitutionConfig>> getInstitutions();
  Future<InstitutionConfig?> getActiveInstitution();
  Future<void> saveInstitution(
    InstitutionConfig institution, {
    bool setActive = false,
  });
  Future<void> setActiveInstitution(String institutionId);

  // Offline Sync queue
  Future<List<SyncQueueItem>> getPendingSyncItems();
  Future<void> enqueueSyncItem(SyncQueueItem item);
  Future<void> markSyncItemCompleted(String id);
}

abstract class AuthRepository {
  Future<User?> getCurrentUser();
  Future<User> loginWithRole({
    required Role role,
    required String name,
    required String department,
  });
  Future<void> logout();
  Future<bool> authenticateBiometric(String localizedReason);
  Future<bool> verifyPin(String pin);
  Future<void> savePin(String pin);
  Future<bool> hasPinConfigured();
}
