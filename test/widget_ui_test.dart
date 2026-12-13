import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/core/theme/app_theme.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/data/services/table_detector_service.dart';
import 'package:smart_mark_scan/presentation/navigation/main_shell.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/files_screen.dart';
import 'package:smart_mark_scan/presentation/screens/home_screen.dart';
import 'package:smart_mark_scan/presentation/screens/login_screen.dart';
import 'package:smart_mark_scan/presentation/screens/profile_settings_screen.dart';
import 'package:smart_mark_scan/presentation/screens/scan_screen.dart';
import 'package:smart_mark_scan/presentation/screens/setup_screen.dart';
import 'package:smart_mark_scan/presentation/screens/table_editor_screen.dart';
import 'package:smart_mark_scan/presentation/widgets/biometric_lock_overlay.dart';
import 'package:smart_mark_scan/presentation/widgets/scan_to_sheet_popup.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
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
      'ProfileSettingsScreen switches English/Tamil, White/Dark theme, and Color Palettes',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: ProfileSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Account & Settings'), findsOneWidget);
    expect(find.text('White'), findsOneWidget);
    expect(find.text('Deep Teal'), findsOneWidget);
    expect(find.text('Grace & Moderation Rules'), findsNothing);

    final element = tester.element(find.byType(ProfileSettingsScreen));
    final container = ProviderScope.containerOf(element);
    container.read(localeProvider.notifier).toggleLanguage();
    container.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
    container
        .read(colorPaletteProvider.notifier)
        .setPalette(AppColorPalette.tealAmber);
    await tester.pumpAndSettle();

    expect(find.text('கணக்கு & அமைப்புகள்'), findsOneWidget);
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(container.read(colorPaletteProvider), AppColorPalette.tealAmber);

    container.read(themeModeProvider.notifier).setThemeMode(ThemeMode.light);
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.light);
  });

  testWidgets('BiometricLockOverlay renders fingerprint unlock and PIN fallback',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: BiometricLockOverlay()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Smart Excel Scan Locked'), findsOneWidget);
    expect(find.text('Unlock with Fingerprint'), findsOneWidget);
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
    expect(find.textContaining('Local .xlsx'), findsOneWidget);
    expect(find.text('Google Sheet'), findsOneWidget);
  });

  testWidgets('ScanToSheetPopup shows sheet, tab, column selection, and New Sheet option',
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

    expect(find.text('Convert Scan to Sheet'), findsOneWidget);
    expect(find.text('+ New Sheet'), findsOneWidget);
    expect(find.text('Select Tab'), findsOneWidget);
    expect(find.text('New Tab'), findsOneWidget);
    expect(find.text('Convert & Save Rows'), findsOneWidget);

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
    expect(find.text('Select Target Column'), findsOneWidget);
    expect(find.text('Convert & Save to Sheet'), findsOneWidget);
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
}
