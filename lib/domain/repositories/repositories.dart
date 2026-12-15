import '../entities/governance.dart';
import '../entities/reports.dart';
import '../entities/scanning.dart';
import '../entities/templates.dart';
import '../entities/user.dart';

/// Repository contracts (Domain layer) implemented by Data layer.
abstract class LocalStorageRepository {
  Future<void> initialize();

  // Sessions & scanned results
  Future<List<ScanSession>> getSessions();
  Future<List<ScanSession>> getSessionsForOwner(String ownerId);
  Future<List<ScanSession>> getTrashedSessionsForOwner(String ownerId);
  Future<void> ensureStarterSessionForOwner({
    required String ownerId,
    required String ownerName,
  });
  Future<void> saveSession(ScanSession session);
  Future<void> softDeleteSession(String sessionId);
  Future<void> restoreSession(String sessionId);
  Future<List<ScanSession>> purgeExpiredTrash({
    Duration retention = const Duration(days: 7),
  });
  Future<void> deleteSession(String sessionId);
  Future<List<ScanResult>> getResultsForSession(String sessionId);
  Future<List<ScanResult>> searchResults(String query, {int? limit});
  Future<List<ScanResult>> searchResultsForOwner(
    String query, {
    required String ownerId,
    int? limit,
  });
  Future<void> saveScanResult(ScanResult result);
  Future<void> saveScanResultsBatch(List<ScanResult> results);
  Future<void> deleteScanResult(String resultId);

  // Templates
  Future<List<AreaTemplate>> getAreaTemplates();
  Future<void> saveAreaTemplate(AreaTemplate template);
  Future<void> deleteAreaTemplate(String id);
  Future<List<TableTemplate>> getTableTemplates();
  Future<void> saveTableTemplate(TableTemplate template);
  Future<void> deleteTableTemplate(String id);

  // Audit history
  Future<List<AuditEntry>> getAuditEntries();
  Future<void> addAuditEntry(AuditEntry entry);

  // Handwriting / OCR corrections (personalization)
  Future<Map<String, String>> getOcrCorrections(String userId);
  Future<void> recordOcrCorrection({
    required String userId,
    required String rawOcr,
    required String correctedValue,
  });

  // Offline Sync queue
  Future<List<SyncQueueItem>> getPendingSyncItems();
  Future<void> enqueueSyncItem(SyncQueueItem item);
  Future<void> markSyncItemCompleted(String id);
  Future<void> updateSyncItemFailure({
    required String id,
    required int retryCount,
    required String lastError,
  });
}

abstract class AuthRepository {
  Future<User?> getCurrentUser();
  Future<User> loginUser({
    required String name,
    String email = '',
    Role role = Role.owner,
  });
  Future<void> logout();
  Future<bool> authenticateBiometric(String localizedReason);
  Future<bool> verifyPin(String pin);
  Future<void> savePin(String pin);
  Future<bool> hasPinConfigured();
}
