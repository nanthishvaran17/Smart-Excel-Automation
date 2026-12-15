import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/tts_voice_service.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/reports.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/entities/templates.dart';
import 'package:smart_mark_scan/domain/repositories/repositories.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/scan_screen.dart';
import 'package:smart_mark_scan/presentation/widgets/scan_to_sheet_popup.dart';

class _InMemoryStorageRepo implements LocalStorageRepository {
  final List<ScanSession> _sessions = [
    ScanSession(
      id: 'SES-1',
      title: 'Quick Scan Sheet',
      excelFilePath: 'Quick_Scan_Sheet.xlsx',
      sheetName: 'Sheet1',
      targetColumn: 'C',
      valueType: ColumnValueType.number,
      mode: ScanMode.document,
      scannedCount: 0,
      ownerId: 'USR-1',
      ownerName: 'User',
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 1),
    ),
  ];
  final List<ScanResult> _results = [];
  final List<AuditEntry> _audits = [];
  final List<SyncQueueItem> _syncQueue = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<List<ScanSession>> getSessions() async =>
      _sessions.where((s) => !s.isTrashed).toList();

  @override
  Future<List<ScanSession>> getSessionsForOwner(String ownerId) async =>
      _sessions.where((s) => s.ownerId == ownerId && !s.isTrashed).toList();

  @override
  Future<List<ScanSession>> getTrashedSessionsForOwner(String ownerId) async =>
      _sessions.where((s) => s.ownerId == ownerId && s.isTrashed).toList();

  @override
  Future<void> ensureStarterSessionForOwner({
    required String ownerId,
    required String ownerName,
  }) async {
    if (_sessions.any((s) => s.ownerId == ownerId)) return;
    _sessions.add(
      ScanSession(
        id: 'SES-QUICK-$ownerId',
        title: 'Quick Scan Sheet',
        excelFilePath: 'Quick_Scan_Sheet.xlsx',
        sheetName: 'Sheet1',
        targetColumn: 'C',
        valueType: ColumnValueType.text,
        mode: ScanMode.table,
        scannedCount: 0,
        ownerId: ownerId,
        ownerName: ownerName,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> saveSession(ScanSession session) async {
    final idx = _sessions.indexWhere((s) => s.id == session.id);
    if (idx >= 0) {
      _sessions[idx] = session;
    } else {
      _sessions.insert(0, session);
    }
  }

  @override
  Future<void> softDeleteSession(String sessionId) async {
    final idx = _sessions.indexWhere((s) => s.id == sessionId);
    if (idx >= 0) {
      _sessions[idx] = _sessions[idx].copyWith(
        deletedAt: DateTime.now(),
        isPinned: false,
      );
    }
  }

  @override
  Future<void> restoreSession(String sessionId) async {
    final idx = _sessions.indexWhere((s) => s.id == sessionId);
    if (idx >= 0) {
      _sessions[idx] = _sessions[idx].copyWith(clearDeletedAt: true);
    }
  }

  @override
  Future<List<ScanSession>> purgeExpiredTrash({
    Duration retention = const Duration(days: 7),
  }) async =>
      const [];

  @override
  Future<void> deleteSession(String sessionId) async {
    _sessions.removeWhere((s) => s.id == sessionId);
  }

  @override
  Future<List<ScanResult>> getResultsForSession(String sessionId) async =>
      _results.where((r) => r.sessionId == sessionId).toList();

  @override
  Future<List<ScanResult>> searchResults(String query, {int? limit}) async =>
      limit != null ? _results.take(limit).toList() : List.of(_results);

  @override
  Future<List<ScanResult>> searchResultsForOwner(
    String query, {
    required String ownerId,
    int? limit,
  }) async {
    final ownedIds = _sessions
        .where((s) => s.ownerId == ownerId && !s.isTrashed)
        .map((s) => s.id)
        .toSet();
    final list = _results.where((r) => ownedIds.contains(r.sessionId)).toList();
    return limit != null ? list.take(limit).toList() : list;
  }

  @override
  Future<void> saveScanResult(ScanResult result) async {
    _results.removeWhere((r) => r.id == result.id);
    _results.add(result);
  }

  @override
  Future<void> saveScanResultsBatch(List<ScanResult> results) async {
    for (final r in results) {
      await saveScanResult(r);
    }
  }

  @override
  Future<void> deleteScanResult(String resultId) async {
    _results.removeWhere((r) => r.id == resultId);
  }

  @override
  Future<List<AreaTemplate>> getAreaTemplates() async => const [];

  @override
  Future<void> saveAreaTemplate(AreaTemplate template) async {}

  @override
  Future<void> deleteAreaTemplate(String id) async {}

  @override
  Future<List<TableTemplate>> getTableTemplates() async => const [];

  @override
  Future<void> saveTableTemplate(TableTemplate template) async {}

  @override
  Future<void> deleteTableTemplate(String id) async {}

  @override
  Future<List<AuditEntry>> getAuditEntries() async => List.of(_audits);

  @override
  Future<void> addAuditEntry(AuditEntry entry) async => _audits.add(entry);

  @override
  Future<Map<String, String>> getOcrCorrections(String userId) async => const {};

  @override
  Future<void> recordOcrCorrection({
    required String userId,
    required String rawOcr,
    required String correctedValue,
  }) async {}

  @override
  Future<List<SyncQueueItem>> getPendingSyncItems() async => List.of(_syncQueue);

  @override
  Future<void> enqueueSyncItem(SyncQueueItem item) async =>
      _syncQueue.add(item);

  @override
  Future<void> markSyncItemCompleted(String id) async {}

  @override
  Future<void> updateSyncItemFailure({
    required String id,
    required int retryCount,
    required String lastError,
  }) async {}
}

class _NoopTtsService extends TtsVoiceService {
  @override
  Future<void> speakConfirmation({
    required String label,
    required String value,
    required String languageCode,
  }) async {}

  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
      });

  testWidgets(
    'Auto Convert on ScanScreen saves verified sample directly into Excel without popup',
    (tester) async {
      final tempDir =
          Directory.systemTemp.createTempSync('sms_autocap_test_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final storage = _InMemoryStorageRepo();
      final excelSvc =
          ExcelService(documentsDirectoryProvider: () async => tempDir);

      final container = ProviderContainer(
        overrides: [
          storageRepositoryProvider.overrideWithValue(storage),
          excelServiceProvider.overrideWithValue(excelSvc),
          ttsVoiceServiceProvider.overrideWithValue(_NoopTtsService()),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() async {
        await container.read(workspaceProvider.notifier).loadAll();
      });

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SmartMarkScanApp(homeOverride: ScanScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Auto'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Auto Convert ON'), findsOneWidget);

      await tester.tap(find.text('Test Sample'));
      await tester.pump();
      for (var i = 0; i < 240; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (container
            .read(workspaceProvider)
            .activeSessionResults
            .isNotEmpty) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ScanToSheetPopup), findsNothing);
      expect(find.textContaining('Saved 1250 to Col C'), findsOneWidget);

      await tester.runAsync(() async {
        final ws = container.read(workspaceProvider);
        final excelPath = ws.activeSession!.excelFilePath;
        final workbook =
            Excel.decodeBytes(await File(excelPath).readAsBytes());
        final sheet = workbook[ws.activeSession!.sheetName];
        expect(sheet.rows[1][0]?.value.toString(), 'INV-101');
        expect(sheet.rows[1][2]?.value.toString(), '1250');
      });
      expect(tester.takeException(), isNull);
    },
  );
}
