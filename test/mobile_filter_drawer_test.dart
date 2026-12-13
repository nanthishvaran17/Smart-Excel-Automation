import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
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
  Future<List<ScanResult>> searchResults(String query) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return results;
    return results
        .where(
          (r) =>
              r.registerNumber.toLowerCase().contains(q) ||
              r.studentName.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('Files filter & sort logic', () {
    final baseTime = DateTime(2026, 12, 12, 10, 0);
    final samples = [
      ScanResult(
        id: 'R1',
        sessionId: 'S1',
        registerNumber: '24CS002',
        studentName: 'Bala',
        rawOcrText: '85',
        confirmedValue: '85',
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
        registerNumber: '24CS001',
        studentName: 'Aarav',
        rawOcrText: '32',
        confirmedValue: '32',
        valueType: ColumnValueType.number,
        digitConfidences: const [
          DigitConfidence(character: '3', confidence: 0.62),
          DigitConfidence(character: '2', confidence: 0.91),
        ],
        overallConfidence: 0.72,
        croppedImagePath: '',
        targetColumn: 'D',
        hasDualEntryMismatch: true,
        dualEntryOtherValue: '35',
        isEncryptedProof: false,
        scannedAt: baseTime.add(const Duration(minutes: 5)),
      ),
      ScanResult(
        id: 'R3',
        sessionId: 'S1',
        registerNumber: '24CS003',
        studentName: 'Charan',
        rawOcrText: 'AB',
        confirmedValue: 'AB',
        valueType: ColumnValueType.number,
        specialStatus: MarkSpecialStatus.absent,
        digitConfidences: const [],
        overallConfidence: 0.98,
        croppedImagePath: '/proofs/r3.enc',
        targetColumn: 'C',
        scannedAt: baseTime.add(const Duration(minutes: 10)),
      ),
    ];

    test('filters by review status, result band, column, and proof flags', () {
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(reviewFilter: MarkReviewFilter.needsReview),
        ).map((e) => e.id),
        ['R2'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(reviewFilter: MarkReviewFilter.verified),
        ).map((e) => e.id),
        ['R3', 'R1'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(resultFilter: MarkResultFilter.pass),
        ).map((e) => e.id),
        ['R1'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(resultFilter: MarkResultFilter.fail),
        ).map((e) => e.id),
        ['R2'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(resultFilter: MarkResultFilter.absent),
        ).map((e) => e.id),
        ['R3'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(columnFilter: 'D'),
        ).map((e) => e.id),
        ['R2'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(withProofOnly: true, encryptedOnly: true),
        ).map((e) => e.id),
        ['R3', 'R1'],
      );
    });

    test('sorts by register number, mark, and confidence', () {
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(sortOption: MarkSortOption.regAsc),
        ).map((e) => e.registerNumber),
        ['24CS001', '24CS002', '24CS003'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(sortOption: MarkSortOption.highestMark),
        ).map((e) => e.id),
        ['R1', 'R2', 'R3'],
      );
      expect(
        applyMarksFilter(
          samples,
          const MarksFilterState(sortOption: MarkSortOption.lowestConfidence),
        ).map((e) => e.id),
        ['R2', 'R1', 'R3'],
      );
    });

    test('filters and sorts sessions by query, mode, and sync state', () {
      final sessions = [
        ScanSession(
          id: 'S1',
          title: 'CS301 Midsem',
          subjectId: 'SUB1',
          subjectName: 'Data Structures',
          examId: 'E1',
          examName: 'Mid',
          excelFilePath: 'cs301.xlsx',
          sheetName: 'Marks',
          targetColumn: 'C',
          valueType: ColumnValueType.number,
          mode: ScanMode.booklet,
          totalExpected: 10,
          scannedCount: 8,
          staffId: 'U1',
          staffName: 'Kavitha',
          isSynced: true,
          createdAt: baseTime,
          updatedAt: baseTime,
        ),
        ScanSession(
          id: 'S2',
          title: 'MA301 Endsem',
          subjectId: 'SUB2',
          subjectName: 'Discrete Math',
          examId: 'E2',
          examName: 'End',
          excelFilePath: 'ma301.xlsx',
          sheetName: 'Marks',
          targetColumn: 'D',
          valueType: ColumnValueType.number,
          mode: ScanMode.table,
          totalExpected: 10,
          scannedCount: 2,
          staffId: 'U2',
          staffName: 'Arun',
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
          'discrete',
        ).map((s) => s.id),
        ['S2'],
      );
    });
  });

  testWidgets(
    'FilesScreen opens Top Pull-Down Filter Drawer and applies filter options',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final fakeRepo = _FakeStorageRepo([
        ScanResult(
          id: 'R1',
          sessionId: 'S1',
          registerNumber: '24CS001',
          studentName: 'Aarav',
          rawOcrText: '85',
          confirmedValue: '85',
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
          registerNumber: '24CS002',
          studentName: 'Bala',
          rawOcrText: '32',
          confirmedValue: '32',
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

      await tester.tap(find.byKey(const ValueKey('files_filter_button')));
      await tester.pumpAndSettle();

      // Verify Top Pull-Down Drawer opens with mobile filter sections
      expect(find.text('Filter & Sort'), findsNWidgets(2));
      expect(find.text('Verification & Review Status'), findsOneWidget);
      expect(find.text('Mark & Attendance Result'), findsOneWidget);
      expect(find.text('Sort Records By'), findsOneWidget);

      // Select Low Confidence inside the top drawer and Apply
      await tester.tap(find.text('Low Confidence').last);
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Apply Filters'));
      await tester.pumpAndSettle();

      // Quick strip reflects active filter count and filters list to 24CS002 only
      expect(find.text('Filter & Sort (1)'), findsOneWidget);
      expect(find.text('24CS002 • Bala'), findsOneWidget);
      expect(find.text('24CS001 • Aarav'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SetupScreen opens mobile-native picker bottom sheet cleanly at 360x640',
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
}
