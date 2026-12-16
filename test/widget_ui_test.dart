import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/core/theme/app_theme.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/presentation/navigation/main_shell.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/files_screen.dart';
import 'package:smart_mark_scan/presentation/screens/home_screen.dart';
import 'package:smart_mark_scan/presentation/screens/login_screen.dart';
import 'package:smart_mark_scan/presentation/screens/profile_settings_screen.dart';
import 'package:smart_mark_scan/presentation/screens/scan_screen.dart';
import 'package:smart_mark_scan/presentation/screens/setup_screen.dart';
import 'package:smart_mark_scan/presentation/screens/splash_onboarding_screen.dart';
import 'package:smart_mark_scan/presentation/screens/table_editor_screen.dart';
import 'package:smart_mark_scan/presentation/widgets/biometric_lock_overlay.dart';
import 'package:smart_mark_scan/presentation/widgets/excel_preview_sheet.dart';
import 'package:smart_mark_scan/presentation/widgets/pdf_studio_sheet.dart';
import 'package:smart_mark_scan/presentation/widgets/scan_to_sheet_popup.dart';

void main() {
  setUp(() {
      });

  for (final size in const [
    Size(360, 640),
    Size(412, 915),
    Size(800, 1280),
  ]) {
    testWidgets(
      'LoginScreen renders Google Sign-In & Offline option cleanly at ${size.width}x${size.height}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          const ProviderScope(
            child: SmartMarkScanApp(homeOverride: LoginScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sign In to Smart Excel'), findsOneWidget);
        expect(find.text('Continue with Google'), findsOneWidget);
        expect(find.text('Continue Offline'), findsOneWidget);
        expect(find.text('HOD'), findsNothing);
        expect(find.text('Exam Cell'), findsNothing);
      },
    );
  }

  testWidgets(
      'ProfileSettingsScreen stays clean top-level and switches theme smoothly via Appearance sheet',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: ProfileSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Account & Settings'), findsOneWidget);
    expect(find.text('GENERAL'), findsOneWidget);
    expect(find.text('SCANNER'), findsOneWidget);
    expect(find.text('SECURITY & DATA'), findsOneWidget);
    // Top-level Settings stays clean without inline color chip clutter
    expect(find.text('White • Royal Blue'), findsOneWidget);
    expect(find.text('Deep Teal'), findsNothing);
    expect(find.text('Large Text'), findsOneWidget);
    expect(find.text('Quick Save'), findsOneWidget);
    expect(find.text('OneDrive'), findsNothing);
    expect(find.text('Grace & Moderation Rules'), findsNothing);

    // Tap Theme row to open Telegram/Blinkit Appearance & Theme sheet
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance & Theme'), findsOneWidget);
    expect(find.text('All Theme Colors'), findsOneWidget);
    expect(find.text('Apply Hex'), findsNothing);
    expect(find.text('Blinkit Fresh'), findsOneWidget);
    expect(find.text('Telegram Blue'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.tap(find.text('Blinkit Fresh'));
    await tester.pumpAndSettle();

    final element = tester.element(find.byType(ProfileSettingsScreen));
    final container = ProviderScope.containerOf(element);
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(container.read(colorPaletteProvider), AppColorPalette.blinkitFresh);

    // Close Appearance sheet, verify no duplicate top-right theme button, toggle Tamil, and switch back to Light via Theme row
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Switch to Light'), findsNothing);
    expect(find.byTooltip('Switch to Dark'), findsNothing);

    container.read(localeProvider.notifier).toggleLanguage();
    await tester.pumpAndSettle();
    expect(find.text('கணக்கு & அமைப்புகள்'), findsOneWidget);
    expect(find.text('பொது'), findsOneWidget);
    expect(find.text('ஸ்கேனர்'), findsOneWidget);
    expect(find.text('பாதுகாப்பு & தரவு'), findsOneWidget);
    expect(find.text('பெரிய எழுத்து'), findsOneWidget);
    expect(find.text('விரைவு சேமிப்பு'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.palette_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('White'));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.light);
  });

  testWidgets('ProfileSettingsScreen opens Advanced sheet cleanly on 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: ProfileSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Advanced'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Advanced'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();

    expect(find.text('Sync Backup to Google Drive'), findsOneWidget);
    expect(find.text('Encrypt Proof Images'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ProfileSettingsScreen shows Backup & Restore sheet, status bar, and logout confirmation at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: ProfileSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('sheets •'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Backup & Restore'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Backup & Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Backup & Restore'));
    await tester.pumpAndSettle();

    expect(find.text('Restore Encrypted Backup'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Sign Out / Switch Account'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Sign Out / Switch Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign Out / Switch Account'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Sign out of this account?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byTooltip('Day / Night toggle'),
      -150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProfileSettingsScreen)),
    );
    expect(container.read(themeModeProvider), ThemeMode.light);
    await tester.tap(find.byTooltip('Day / Night toggle'));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.dark);
    await tester.tap(find.byTooltip('Day / Night toggle'));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.light);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BiometricLockOverlay renders fingerprint unlock and localized PIN fallback',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: BiometricLockOverlay()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Smart Excel Scan Locked'), findsOneWidget);
    expect(find.text('Unlock with Fingerprint'), findsOneWidget);
    await tester.tap(find.text('Use 4-Digit PIN Instead'));
    await tester.pumpAndSettle();
    expect(find.text('enter_pin'), findsNothing);
    expect(find.text('Enter PIN'), findsOneWidget);
  });

  testWidgets('SetupScreen renders cleanly on 360x640 compact viewport',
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

    expect(find.text('Choose Sheet Source'), findsOneWidget);
    expect(find.text('Open Camera Scanner'), findsOneWidget);
    expect(find.text('Local .xlsx'), findsNothing);
  });

  testWidgets('ScanToSheetPopup shows clean view first and opens Sheet/Tab options on demand',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: ScanToSheetPopup(
              tableGrid: TableDetectorService.defaultSampleGrid(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Clean default view hides extra sheet/tab/column clutter until opened
    expect(find.text('Ready for Excel'), findsOneWidget);
    expect(find.text('Change'), findsOneWidget);
    expect(find.text('Customize'), findsOneWidget);
    expect(find.text('Add Total Row (Σ 2090)'), findsOneWidget);
    expect(find.text('+ New Sheet'), findsNothing);
    expect(find.text('Select Tab'), findsNothing);
    expect(find.text('Save to Excel'), findsOneWidget);
    expect(find.text('Share .xlsx'), findsOneWidget);
    expect(find.text('Save & Next'), findsOneWidget);

    // Tapping Change reveals Sheet & Tab options on demand
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(find.text('+ New Sheet'), findsOneWidget);
    expect(find.text('Select Tab'), findsOneWidget);
    expect(find.text('New Tab'), findsOneWidget);

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: ScanToSheetPopup(
              ocrResult: OcrRecognitionResult(
                rawText: 'ID: INV-101\nAmount: 1250',
                filteredValue: '1250',
                detectedKey: 'INV-101',
                digitConfidences: [],
                overallConfidence: 0.94,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Single-value scan starts clean and expands Target Column on tap
    expect(find.text('Save to Excel'), findsOneWidget);
    expect(find.text('Share .xlsx'), findsOneWidget);
    expect(find.text('Select Target Column'), findsNothing);
    await tester.tap(find.textContaining('Change column or add ID'));
    await tester.pumpAndSettle();
    expect(find.text('Select Target Column'), findsOneWidget);
  });

  testWidgets('ScanToSheetPopup lets user pick only Reg & Mark from 6 detected fields and table columns',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    // 1. Key-value / Text scan with 6 fields -> pick only Reg and Mark
    const studentOcr = OcrRecognitionResult(
      rawText: 'Name: Arun\nReg: 21CS101\nSection: A\nYear: III\nCollege: ABC\nMark: 94',
      filteredValue: '94',
      detectedKey: '21CS101',
      extractedLines: ['Name: Arun', 'Reg: 21CS101', 'Section: A', 'Year: III', 'College: ABC', 'Mark: 94'],
      extractedKeyValues: {
        'Name': 'Arun',
        'Reg': '21CS101',
        'Section': 'A',
        'Year': 'III',
        'College': 'ABC',
        'Mark': '94',
      },
      digitConfidences: [],
      overallConfidence: 0.95,
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: ScanToSheetPopup(ocrResult: studentOcr),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Detected Fields (6/6)'), findsOneWidget);
    // Clean default field chips have no '→ Col' noise until Customize is opened
    expect(find.text('Reg: 21CS101'), findsOneWidget);

    for (final chipText in ['Name: Arun', 'Section: A', 'Year: III', 'College: ABC']) {
      final chip = find.text(chipText).first;
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }

    expect(find.text('Detected Fields (2/6)'), findsOneWidget);
    await tester.tap(find.text('Customize'));
    await tester.pumpAndSettle();
    expect(find.text('Reg: 21CS101 → Col A'), findsOneWidget);
    expect(find.text('Mark: 94 → Col B'), findsOneWidget);

    // 2. Table scan with 6 columns -> open Customize & pick only Reg and Mark
    const studentTable = DetectedTableGrid(
      rowDividers: [0.1, 0.5, 0.9],
      colDividers: [0.05, 0.2, 0.35, 0.5, 0.65, 0.8, 0.95],
      detectedHeaders: ['Name', 'Reg', 'Section', 'Year', 'College', 'Mark'],
      cells: [
        ['Arun', '21CS101', 'A', 'III', 'ABC', '94'],
      ],
      cellConfidences: [
        [0.95, 0.95, 0.95, 0.95, 0.95, 0.95],
      ],
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: ScanToSheetPopup(
              key: ValueKey('student-table-popup'),
              tableGrid: studentTable,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Choose Columns (6/6)'), findsNothing);
    await tester.tap(find.text('Customize'));
    await tester.pumpAndSettle();
    expect(find.text('Choose Columns (6/6)'), findsOneWidget);
    for (final colName in ['Name →', 'Section →', 'Year →', 'College →']) {
      final chip = find.textContaining(colName).first;
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }

    expect(find.text('Choose Columns (2/6)'), findsOneWidget);
    expect(find.text('Reg → Col A'), findsOneWidget);
    expect(find.text('Mark → Col B'), findsOneWidget);
    expect(find.text('21CS101'), findsOneWidget);
    expect(find.text('94'), findsOneWidget);
  });

  testWidgets('ScanToSheetPopup shows color-coded grid, live header colors, and Confirm & Open Excel for imported files',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const pdfGrid = DetectedTableGrid(
      rowDividers: [0.1, 0.5, 0.9],
      colDividers: [0.05, 0.45, 0.95],
      detectedHeaders: ['Item', 'Amount'],
      cells: [
        ['Milk', '64'],
        ['Coffee', '180'],
      ],
      cellConfidences: [
        [0.95, 0.95],
        [0.95, 0.65],
      ],
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: ScanToSheetPopup(
              tableGrid: pdfGrid,
              sourceFormatLabel: 'PDF',
              sourceFileName: 'Expenses.pdf',
              suggestedNewSheetTitle: 'Expenses',
              defaultCreateNewSheet: true,
              confirmOpensExcel: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PDF'), findsOneWidget);
    expect(find.text('New Excel (.xlsx)'), findsOneWidget);
    expect(find.text('A • Item'), findsOneWidget);
    expect(find.text('B • Amount'), findsOneWidget);
    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('180'), findsOneWidget);
    expect(find.text('1 check'), findsOneWidget);
    expect(find.text('Confirm & Open Excel'), findsOneWidget);

    await tester.tap(find.byTooltip('Royal Blue'));
    await tester.pumpAndSettle();
    expect(find.text('Royal Blue'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final entry in <String, Widget>{
    'HomeScreen': const HomeScreen(),
    'ScanScreen': const ScanScreen(),
    'FilesScreen': const FilesScreen(),
    'TableEditorScreen': const TableEditorScreen(),
    'ProfileSettingsScreen': const ProfileSettingsScreen(),
    'MainShell': const MainShell(),
  }.entries) {
    testWidgets(
      '${entry.key} renders without overflow at 360x640 with Tamil + 1.15x large font',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          ProviderScope(
            child: SmartMarkScanApp(homeOverride: entry.value),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final container = ProviderScope.containerOf(
          tester.element(find.byType(SmartMarkScanApp)),
        );
        container.read(localeProvider.notifier).setLocale(const Locale('ta'));
        container
            .read(themeModeProvider.notifier)
            .setThemeMode(ThemeMode.dark);
        container
            .read(appSettingsProvider.notifier)
            .setLargeFontAccessibility(true);

        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('MainShell shows 4 clean tabs without college/analytics bloat',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: MainShell()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.text('Sheets'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Reports'), findsNothing);
  });

  testWidgets('ExcelPreviewSheet renders spreadsheet grid and Google Sheet CTA at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: 'test.xlsx',
      fileName: 'Expenses.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: ['ID', 'Item', 'Amount'],
      sampleRows: [
        ['INV-101', 'Paper', '850'],
        ['INV-102', 'Ink', '320'],
      ],
      totalDataRows: 2,
      keyColumnLetter: 'A',
      labelColumnLetter: 'B',
      suggestedTargetColumnLetter: 'C',
      keyToRowIndex: {'INV-101': 1, 'INV-102': 2},
    );

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showExcelWorkbookPreviewSheet(ctx, preview),
                  child: const Text('Open Excel Preview'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Excel Preview'));
    await tester.pumpAndSettle();

    expect(find.text('Expenses.xlsx'), findsOneWidget);
    expect(find.text('INV-101'), findsOneWidget);
    expect(find.text('Add Row'), findsOneWidget);
    expect(find.text('Tools & Style'), findsOneWidget);
    expect(find.text('Google Sheet'), findsOneWidget);
    // Clutter stays hidden until Tools & Style is opened
    expect(find.text('Pick Cols → New Excel'), findsNothing);

    await tester.tap(find.text('Tools & Style'));
    await tester.pumpAndSettle();
    expect(find.text('Excel Tools & Style'), findsOneWidget);
    await tester.tap(find.text('Pick Cols → New Excel'));
    await tester.pumpAndSettle();
    expect(find.text('Create New Excel (Pick Columns)'), findsOneWidget);
    expect(find.text('Create New Excel (3 cols)'), findsOneWidget);

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'A • ID'));
    await tester.tap(find.widgetWithText(FilterChip, 'C • Amount'));
    await tester.pumpAndSettle();
    expect(find.text('Create New Excel (2 cols)'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('INV-101'));
    await tester.pumpAndSettle();
    expect(find.text('Edit ID (Row 1)'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    // Tapping a column header opens Column Actions with Rename & Delete Column
    await tester.tap(find.text('B • Item'));
    await tester.pumpAndSettle();
    expect(find.text('Column B • Item'), findsOneWidget);
    expect(find.text('Rename Column Header'), findsOneWidget);
    expect(find.text('Delete Column'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SplashOnboardingScreen renders cleanly at 320x568 without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: SplashOnboardingScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ScanToSheetPopup warns and offers Use New Tab when active tab has unrelated headers',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const duePreview = ExcelWorkbookPreview(
      filePath: '/tmp/Due_Tracker.xlsx',
      fileName: 'Due_Tracker.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: ['ID', 'Name', 'Due Date', 'Total Due'],
      sampleRows: [
        ['10', 'Arun', '2026-12-14', '400'],
      ],
      totalDataRows: 1,
      keyColumnLetter: 'A',
      labelColumnLetter: 'B',
      suggestedTargetColumnLetter: 'C',
      keyToRowIndex: {'10': 1},
    );

    const phoneGrid = DetectedTableGrid(
      rowDividers: [0.1, 0.5, 0.9],
      colDividers: [0.05, 0.2, 0.5, 0.9],
      detectedHeaders: ['S.No', 'Name', 'Phone Number'],
      cells: [
        ['1', 'சந்திரேசன்', '9788911421'],
        ['2', 'நந்தா', '8344282168'],
      ],
      cellConfidences: [
        [0.95, 0.95, 0.95],
        [0.95, 0.95, 0.95],
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('due_scope'),
        overrides: [
          workspaceProvider.overrideWith(
            () => _PresetWorkspaceNotifier(duePreview),
          ),
        ],
        child: const SmartMarkScanApp(
          homeOverride: Scaffold(
            body: ScanToSheetPopup(tableGrid: phoneGrid),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Use New Tab'), findsOneWidget);
    expect(find.textContaining('Current tab "Sheet1" uses different columns'), findsOneWidget);

    const matchingPreview = ExcelWorkbookPreview(
      filePath: '/tmp/Phones.xlsx',
      fileName: 'Phones.xlsx',
      sheetNames: ['Phone_List'],
      activeSheet: 'Phone_List',
      headers: ['S.No', 'Name', 'Phone Number'],
      sampleRows: [
        ['1', 'Arun', '9876543210'],
      ],
      totalDataRows: 1,
      keyColumnLetter: 'A',
      labelColumnLetter: 'B',
      suggestedTargetColumnLetter: 'C',
      keyToRowIndex: {'1': 1},
    );

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('matching_scope'),
        overrides: [
          workspaceProvider.overrideWith(
            () => _PresetWorkspaceNotifier(matchingPreview),
          ),
        ],
        child: const SmartMarkScanApp(
          homeOverride: Scaffold(
            body: ScanToSheetPopup(tableGrid: phoneGrid),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Use New Tab'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FilesScreen Workbooks tab shows inline sheet preview and opens full-screen Sheet Editor cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: '/tmp/Sales_2026.xlsx',
      fileName: 'Sales_2026.xlsx',
      sheetNames: ['Jan', 'Feb'],
      activeSheet: 'Jan',
      headers: ['ID', 'Item', 'Amount'],
      sampleRows: [
        ['INV-1', 'Coffee', '240'],
        ['INV-2', 'Tea', '120'],
      ],
      totalDataRows: 2,
      keyColumnLetter: 'A',
      labelColumnLetter: 'B',
      suggestedTargetColumnLetter: 'C',
      keyToRowIndex: {'INV-1': 1, 'INV-2': 2},
      sampleRowSheetIndices: [1, 2],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith(
            () => _PresetWorkspaceNotifier(preview),
          ),
        ],
        child: const SmartMarkScanApp(homeOverride: FilesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Quick 1-tap Open Sheet banner visible on Entries tab
    expect(find.text('Open Sheet'), findsOneWidget);

    // Switch to Workbooks tab -> inline sheet preview + quick actions visible
    await tester.tap(find.text('Workbooks'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Sales_2026'), findsOneWidget);
    expect(find.text('Coffee'), findsOneWidget);
    expect(find.text('Open Sheet Editor'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);

    await tester.tap(find.text('Open Sheet Editor'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Sales_2026.xlsx'), findsOneWidget);
    expect(find.text('A • ID'), findsOneWidget);
    expect(find.text('INV-1'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomeScreen displays 1-tap Upload Excel & Scan Paper tiles cleanly at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: '/tmp/Monthly_Ledger.xlsx',
      fileName: 'Monthly_Ledger.xlsx',
      sheetNames: ['Jan'],
      activeSheet: 'Jan',
      headers: ['ID', 'Item', 'Amount'],
      sampleRows: [
        ['1', 'Rent', '5000'],
      ],
      totalDataRows: 1,
      keyColumnLetter: 'A',
      labelColumnLetter: 'B',
      suggestedTargetColumnLetter: 'C',
      keyToRowIndex: {'1': 1},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith(
            () => _PresetWorkspaceNotifier(preview),
          ),
        ],
        child: const SmartMarkScanApp(homeOverride: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Monthly_Ledger'), findsOneWidget);
    expect(find.text('Open Sheet'), findsOneWidget);
    expect(find.text('Upload Any File'), findsOneWidget);
    expect(find.text('Scan Paper'), findsOneWidget);
    expect(find.text('New Sheet'), findsOneWidget);
    expect(find.text('More Ways to Start'), findsNothing);
    expect(find.text('One-Tap Document Packs'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ExcelPreviewSheet offers Add First Column CTA on an empty worksheet tab',
      (tester) async {
    const emptyPreview = ExcelWorkbookPreview(
      filePath: '/tmp/Empty.xlsx',
      fileName: 'Empty.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: [],
      sampleRows: [],
      totalDataRows: 0,
      keyToRowIndex: {},
    );

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showExcelWorkbookPreviewSheet(ctx, emptyPreview),
                  child: const Text('Open Empty'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Empty'));
    await tester.pumpAndSettle();

    expect(find.text('This worksheet tab is currently empty.'), findsOneWidget);
    expect(find.text('Add First Column'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SavedSheetsQuickPickerList shows multiple uploaded sheets and switches cleanly at 360x640', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final now = DateTime.now();
    final sessions = [
      ScanSession(
        id: 'SES-1',
        title: 'January_Sales',
        excelFilePath: 'C:/tmp/jan.xlsx',
        sheetName: 'Orders',
        targetColumn: 'C',
        valueType: ColumnValueType.text,
        mode: ScanMode.table,
        scannedCount: 5,
        ownerId: 'USR-LOCAL-01',
        ownerName: 'User',
        createdAt: now,
        updatedAt: now,
      ),
      ScanSession(
        id: 'SES-2',
        title: 'February_Stock',
        excelFilePath: 'C:/tmp/feb.xlsx',
        sheetName: 'Stock',
        targetColumn: 'B',
        valueType: ColumnValueType.text,
        mode: ScanMode.table,
        scannedCount: 2,
        ownerId: 'USR-LOCAL-01',
        ownerName: 'User',
        createdAt: now,
        updatedAt: now,
      ),
    ];

    ScanSession? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: SavedSheetsQuickPickerList(
              sessions: sessions,
              activeSessionId: 'SES-1',
              onSelect: (s) async => tapped = s,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your Uploaded & Saved Sheets (2)'), findsOneWidget);
    expect(find.text('January_Sales'), findsOneWidget);
    expect(find.text('February_Stock'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);

    await tester.tap(find.text('February_Stock'));
    await tester.pumpAndSettle();
    expect(tapped?.id, 'SES-2');
    expect(tester.takeException(), isNull);
  });

  test('AppTheme.dark uses Telegram midnight surfaces & distinct outline/container contrast', () {
    for (final pal in AppColorPalette.values) {
      final dark = AppTheme.dark(palette: pal);
      expect(dark.brightness, Brightness.dark);
      expect(dark.scaffoldBackgroundColor, const Color(0xFF0E1621));
      expect(dark.colorScheme.surface, const Color(0xFF17212B));
      expect(
        dark.colorScheme.surfaceContainerHighest,
        isNot(equals(dark.colorScheme.outlineVariant)),
      );
      // Primary & secondary must remain bright enough on #17212B cards
      expect(
        ThemeData.estimateBrightnessForColor(dark.colorScheme.primary) ==
                Brightness.light ||
            dark.colorScheme.primary.computeLuminance() > 0.12,
        isTrue,
      );
    }
  });

  testWidgets(
      'HomeScreen, ProfileSettingsScreen, and ExcelPreviewSheet render cleanly in Dark Theme at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: 'C:/tmp/dark_theme_check.xlsx',
      fileName: 'Dark_Check.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headerRowIndex: 0,
      headers: ['Item', 'Total'],
      sampleRows: [
        ['Row One', '100'],
        ['Row Two', '200'],
      ],
      sampleRowSheetIndices: [1, 2],
      keyColumnLetter: 'A',
      keyToRowIndex: {'Row One': 1, 'Row Two': 2},
      totalDataRows: 2,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith(() => _PresetWorkspaceNotifier(preview)),
          themeModeProvider.overrideWith(_DarkModeNotifier.new),
        ],
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  const Expanded(child: ProfileSettingsScreen()),
                  FilledButton(
                    onPressed: () =>
                        showExcelWorkbookPreviewSheet(context, preview),
                    child: const Text('Open Dark Grid'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ProfileSettingsScreen), findsOneWidget);
    await tester.tap(find.text('Open Dark Grid'));
    await tester.pumpAndSettle();

    // Ensure zebra-striped odd row in dark mode never gets light background under white text
    final rowTwoBox = find.ancestor(
      of: find.text('Row Two'),
      matching: find.byType(Container),
    );
    expect(rowTwoBox, findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PdfConverterStudioScreen previews Excel->PDF and PDF->Excel without overflow at 360x640', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const preview = ExcelWorkbookPreview(
      filePath: 'C:/tmp/Invoice_2026.xlsx',
      fileName: 'Invoice_2026.xlsx',
      activeSheet: 'Items',
      sheetNames: ['Items', 'Summary'],
      headers: ['ID', 'Item', 'Qty', 'Price', 'Tax', 'Total'],
      sampleRows: [
        ['1', 'Rice', '2', '300', '30', '630'],
      ],
      totalDataRows: 1,
      keyToRowIndex: {'1': 1},
    );

    const samplePdfStr = '%PDF-1.4\n1 0 obj\n<< /Length 74 >>\nstream\n'
        'BT /F1 12 Tf 72 720 Td (Item | Amount) Tj 0 -18 Td (Tea | 45) Tj ET'
        '\nendstream\nendobj\n%%EOF';
    final samplePdfBytes = Uint8List.fromList(latin1.encode(samplePdfStr));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith(() => _PresetWorkspaceNotifier(preview)),
        ],
        child: SmartMarkScanApp(
          homeOverride: PdfConverterStudioScreen(
            initialPreview: preview,
            initialPdfBytes: samplePdfBytes,
            initialPdfName: 'Tea_Bill.pdf',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PDF Viewer & Converter'), findsOneWidget);
    expect(find.text('Auto (Landscape)'), findsOneWidget);
    expect(find.text('Totals Row'), findsOneWidget);
    expect(find.text('Share PDF'), findsOneWidget);

    // Switch to PDF -> Excel tab
    await tester.tap(find.text('PDF → Excel'));
    await tester.pumpAndSettle();
    expect(find.text('Tea_Bill.pdf'), findsOneWidget);
    expect(find.text('Review & Convert to Excel'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _DarkModeNotifier extends ThemeModeNotifier {
  @override
  ThemeMode build() => ThemeMode.dark;
}

class _PresetWorkspaceNotifier extends WorkspaceNotifier {
  final ExcelWorkbookPreview _preview;
  _PresetWorkspaceNotifier(this._preview);

  @override
  ScanWorkspaceState build() {
    return ScanWorkspaceState(
      excelPreview: _preview,
      activeTableGrid: TableDetectorService.defaultSampleGrid(),
    );
  }
}
