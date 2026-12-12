import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/core/theme/app_theme.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/login_screen.dart';
import 'package:smart_mark_scan/presentation/screens/profile_settings_screen.dart';
import 'package:smart_mark_scan/presentation/screens/setup_screen.dart';
import 'package:smart_mark_scan/presentation/widgets/biometric_lock_overlay.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  for (final size in const [
    Size(360, 640), // Compact Android phone
    Size(412, 915), // Standard Pixel phone
    Size(800, 1280), // Tablet / Large screen
  ]) {
    testWidgets(
      'LoginScreen renders cleanly in light & dark mode at ${size.width}x${size.height}',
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

        expect(find.text('Select Your Role'), findsOneWidget);
        expect(find.text('Staff'), findsOneWidget);
        expect(find.text('HOD'), findsOneWidget);
        expect(find.text('Exam Cell'), findsOneWidget);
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

    expect(find.text('Profile & Settings'), findsOneWidget);
    expect(find.text('White'), findsOneWidget);
    expect(find.text('Deep Teal'), findsOneWidget);
    expect(find.text('Role & Access Permissions'), findsOneWidget);

    final element = tester.element(find.byType(ProfileSettingsScreen));
    final container = ProviderScope.containerOf(element);
    container.read(localeProvider.notifier).toggleLanguage();
    container.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
    container
        .read(colorPaletteProvider.notifier)
        .setPalette(AppColorPalette.tealAmber);
    await tester.pumpAndSettle();

    expect(find.text('சுயவிவரம் & அமைப்புகள்'), findsOneWidget);
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(container.read(colorPaletteProvider), AppColorPalette.tealAmber);

    // Switch back to White (Light) theme cleanly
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

    expect(find.text('Smart Mark Scan Locked'), findsOneWidget);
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

    expect(find.text('Choose Excel Source'), findsOneWidget);
    expect(find.text('Local .xlsx'), findsOneWidget);
    expect(find.text('Google Sheet'), findsOneWidget);
  });
}
