import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path/path.dart' as p;
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/datasources/local_database.dart';
import 'package:smart_mark_scan/data/repositories/local_storage_repository.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/permission_service.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/result_bottom_sheet.dart';
import 'package:smart_mark_scan/presentation/screens/scan_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _GrantedPermissionService extends PermissionService {
  @override
  Future<AppPermissionStatus> ensureCameraPermission() async =>
      AppPermissionStatus.granted;

  @override
  Future<AppPermissionStatus> ensureStoragePermission() async =>
      AppPermissionStatus.granted;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
    'Auto Capture on ScanScreen saves verified sample mark directly into Excel without modal confirmation',
    (tester) async {
      final tempDir = await Directory.systemTemp.createTemp('sms_autocap_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final db = LocalDatabase(customPath: p.join(tempDir.path, 'auto.db'));
      final storage = SqliteStorageRepository(db);
      final excelSvc =
          ExcelService(documentsDirectoryProvider: () async => tempDir);

      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWithValue(db),
          storageRepositoryProvider.overrideWithValue(storage),
          excelServiceProvider.overrideWithValue(excelSvc),
          permissionServiceProvider.overrideWithValue(_GrantedPermissionService()),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      await container.read(workspaceProvider.notifier).loadAll();

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SmartMarkScanApp(homeOverride: ScanScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Enable Auto Capture to Excel
      await tester.tap(find.text('Auto'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Auto Excel ON'), findsOneWidget);

      // Trigger Test Sample while Auto Capture is ON -> saves directly to Excel
      await tester.tap(find.text('Test Sample'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      // ResultBottomSheet must NOT open for high-confidence auto-capture
      expect(find.byType(ResultBottomSheet), findsNothing);
      expect(find.textContaining('Auto-saved 24CS001 → 85'), findsAtLeastNWidgets(1));

      // Verify the actual .xlsx file on disk contains 85 in Col C for 24CS001
      final ws = container.read(workspaceProvider);
      final excelPath = ws.activeSession!.excelFilePath;
      final workbook = Excel.decodeBytes(await File(excelPath).readAsBytes());
      final sheet = workbook[ws.activeSession!.sheetName];
      expect(sheet.rows[1][0]?.value.toString(), '24CS001');
      expect(sheet.rows[1][2]?.value.toString(), '85');

      // Re-scanning the same sample in Auto mode skips duplicate cleanly
      await tester.tap(find.text('Test Sample'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.textContaining('Already in Excel: 24CS001'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
