import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/repositories/repositories.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/files_screen.dart';
import 'package:smart_mark_scan/presentation/screens/setup_screen.dart';

class _FakeStorageRepo implements LocalStorageRepository {
  final List<ScanResult> results;
  _FakeStorageRepo(this.results);

  @override
  Future<List<ScanResult>> searchResults(String query, {int? limit}) async {
    final q = query.trim().toLowerCase();
    final list = q.isEmpty
        ? results
        : results
            .where(
              (r) =>
                  r.rowKey.toLowerCase().contains(q) ||
                  r.rowLabel.toLowerCase().contains(q),
            )
            .toList();
    return limit != null ? list.take(limit).toList() : list;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
      });

  group('Files filter & sort logic', () {
    final baseTime = DateTime(2026, 12, 12, 10, 0);
    final samples = [
      ScanResult(
        id: 'R1',
        sessionId: 'S1',
        rowKey: 'INV-102',
        rowLabel: 'Paper',
        rawOcrText: '850',
        confirmedValue: '850',
        valueType: ColumnValueType.number,
        digitConfidences: const [
          DigitConfidence(character: '8', confidence: 0.95),
          DigitConfidence(character: '5', confidence: 0.94),
        ],
        overallConfidence: 0.95,
        croppedImagePath: '/proofs/r1.enc',
        targetColumn: 'C',
        scannedAt: baseTime,
      ),
      ScanResult(
        id: 'R2',
        sessionId: 'S1',
        rowKey: 'INV-101',
        rowLabel: 'Ink',
        rawOcrText: '320',
        confirmedValue: '320',
        valueType: ColumnValueType.number,
        digitConfidences: const [
          DigitConfidence(character: '3', confidence: 0.62),
          DigitConfidence(character: '2', confidence: 0.91),
        ],
        overallConfidence: 0.72,
        croppedImagePath: '',
        targetColumn: 'D',
        isEncryptedProof: false,
        scannedAt: baseTime.add(const Duration(minutes: 5)),
      ),
    ];

    test('filters by confidence status, column, and proof flags', () {
      expect(
        applyEntriesFilter(
          samples,
          const EntriesFilterState(reviewFilter: EntryReviewFilter.needsReview),
        ).map((e) => e.id),
        ['R2'],
      );
      expect(
        applyEntriesFilter(
          samples,
          const EntriesFilterState(reviewFilter: EntryReviewFilter.verified),
        ).map((e) => e.id),
        ['R1'],
      );
      expect(
        applyEntriesFilter(
          samples,
          const EntriesFilterState(columnFilter: 'D'),
        ).map((e) => e.id),
        ['R2'],
      );
      expect(
        applyEntriesFilter(
          samples,
          const EntriesFilterState(withProofOnly: true, encryptedOnly: true),
        ).map((e) => e.id),
        ['R1'],
      );
    });

    test('sorts by key, value, and confidence', () {
      expect(
        applyEntriesFilter(
          samples,
          const EntriesFilterState(sortOption: EntrySortOption.keyAsc),
        ).map((e) => e.rowKey),
        ['INV-101', 'INV-102'],
      );
      expect(
        applyEntriesFilter(
          samples,
          const EntriesFilterState(sortOption: EntrySortOption.highestValue),
        ).map((e) => e.id),
        ['R1', 'R2'],
      );
      expect(
        applyEntriesFilter(
          samples,
          const EntriesFilterState(sortOption: EntrySortOption.lowestConfidence),
        ).map((e) => e.id),
        ['R2', 'R1'],
      );
    });

    test('filters and sorts sessions by query, mode, and sync state', () {
      final sessions = [
        ScanSession(
          id: 'S1',
          title: 'Expenses Sheet',
          excelFilePath: 'expenses.xlsx',
          sheetName: 'Sheet1',
          targetColumn: 'C',
          valueType: ColumnValueType.number,
          mode: ScanMode.document,
          scannedCount: 8,
          ownerId: 'U1',
          ownerName: 'User',
          isSynced: true,
          createdAt: baseTime,
          updatedAt: baseTime,
        ),
        ScanSession(
          id: 'S2',
          title: 'Inventory Table',
          excelFilePath: 'inventory.xlsx',
          sheetName: 'Stock',
          targetColumn: 'D',
          valueType: ColumnValueType.number,
          mode: ScanMode.table,
          scannedCount: 2,
          ownerId: 'U2',
          ownerName: 'User',
          isSynced: false,
          createdAt: baseTime,
          updatedAt: baseTime.add(const Duration(hours: 1)),
        ),
      ];

      expect(
        applySessionsFilter(
          sessions,
          const SessionsFilterState(
            modeFilter: SessionModeFilter.table,
            syncFilter: SessionSyncFilter.offlineSaved,
          ),
          'inventory',
        ).map((s) => s.id),
        ['S2'],
      );
    });
  });

  testWidgets(
    'FilesScreen opens Bottom Filter Sheet from bottom for Entries & Workbooks and applies filter options',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final fakeRepo = _FakeStorageRepo([
        ScanResult(
          id: 'R1',
          sessionId: 'S1',
          rowKey: 'INV-101',
          rowLabel: 'Paper',
          rawOcrText: '850',
          confirmedValue: '850',
          valueType: ColumnValueType.number,
          digitConfidences: const [
            DigitConfidence(character: '8', confidence: 0.95),
            DigitConfidence(character: '5', confidence: 0.95),
          ],
          overallConfidence: 0.95,
          croppedImagePath: '',
          targetColumn: 'C',
          scannedAt: DateTime(2026, 12, 12),
        ),
        ScanResult(
          id: 'R2',
          sessionId: 'S1',
          rowKey: 'INV-102',
          rowLabel: 'Ink',
          rawOcrText: '320',
          confirmedValue: '320',
          valueType: ColumnValueType.number,
          digitConfidences: const [
            DigitConfidence(character: '3', confidence: 0.60),
          ],
          overallConfidence: 0.65,
          croppedImagePath: '',
          targetColumn: 'C',
          scannedAt: DateTime(2026, 12, 12),
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const SmartMarkScanApp(homeOverride: FilesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('files_appbar_filter_button')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('files_filter_button')));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Filter & Sort'), findsOneWidget);
      expect(find.text('OCR Confidence Status'), findsOneWidget);
      expect(find.text('Sort Entries By'), findsOneWidget);
      expect(find.text('Low Confidence'), findsNothing);

      await tester.tap(find.text('Needs Review').last);
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Apply Filters'));
      await tester.pumpAndSettle();

      expect(find.text('1 filter applied'), findsOneWidget);
      expect(find.text('Filter & Sort (1)'), findsNothing);
      expect(find.text('INV-102 • Ink'), findsOneWidget);
      expect(find.text('INV-101 • Paper'), findsNothing);

      // Verify Workbooks/Sheets filter also opens from bottom
      await tester.tap(find.text('Workbooks'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files_filter_button')));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Filter & Sort Sheets'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SetupScreen opens column picker bottom sheet cleanly at 360x640',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const ProviderScope(
          child: SmartMarkScanApp(homeOverride: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Col C'));
      await tester.pumpAndSettle();

      expect(find.text('Target Excel Column'), findsWidgets);
      expect(find.text('Column A'), findsOneWidget);

      await tester.tap(find.text('Column A'));
      await tester.pumpAndSettle();

      expect(find.text('Col A'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FilesScreen proof popup aligns long multi-column entry cleanly without crushing rowKey on 360x640',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final longResult = ScanResult(
        id: 'LONG-1',
        sessionId: 'S1',
        rowKey: '23CI001 QS',
        rowLabel: 'Student Roster',
        rawOcrText: '0 QS | Showing all 563 students | AB | AS | AS',
        confirmedValue:
            '0 QS | • Showing all 563 students | AB | AS | AS | AADITHI S | 133',
        valueType: ColumnValueType.text,
        digitConfidences: const [DigitConfidence(character: '0', confidence: 0.92)],
        overallConfidence: 0.92,
        croppedImagePath: '',
        excelRowIndex: 3,
        targetColumn: 'C',
        scannedAt: DateTime(2026, 12, 14, 6, 45),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageRepositoryProvider
                .overrideWithValue(_FakeStorageRepo([longResult])),
          ],
          child: const SmartMarkScanApp(homeOverride: FilesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('23CI001 QS • Student Roster'));
      await tester.pumpAndSettle();

      expect(find.text('23CI001 QS'), findsOneWidget);
      expect(
        tester.getSize(find.text('23CI001 QS')).width,
        greaterThan(150),
      );
      expect(
        find.textContaining('Showing all 563 students'),
        findsWidgets,
      );
      expect(find.text('Close'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FilesScreen initialTab=1 opens Workbooks with quick actions cleanly at 360x640',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageRepositoryProvider.overrideWithValue(_FakeStorageRepo(const [])),
          ],
          child: const SmartMarkScanApp(homeOverride: FilesScreen(initialTab: 1)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New'), findsOneWidget);
      expect(find.text('Upload'), findsOneWidget);
      expect(find.text('Google'), findsOneWidget);
      expect(find.textContaining('Saved Sheets ('), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
