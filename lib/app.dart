import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'presentation/l10n/app_localizations.dart';
import 'presentation/providers/app_providers.dart';
import 'presentation/screens/splash_onboarding_screen.dart';

class SmartMarkScanApp extends ConsumerWidget {
  final Widget? homeOverride;

  const SmartMarkScanApp({super.key, this.homeOverride});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(localeProvider);
    final themeMode = ref.watch(themeModeProvider);
    final palette = ref.watch(colorPaletteProvider);
    final customColors = ref.watch(customThemeColorsProvider);
    final largeFont = ref.watch(
      appSettingsProvider.select((s) => s.largeFontAccessibility),
    );

    return MaterialApp(
      title: 'Smart Excel Scan',
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: themeMode,
      theme: AppTheme.light(palette: palette, customColors: customColors),
      darkTheme: AppTheme.dark(palette: palette, customColors: customColors),
      themeAnimationDuration: const Duration(milliseconds: 380),
      themeAnimationCurve: Curves.easeInOutCubic,
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final overlayStyle = SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        );
        final content = child ?? const SizedBox.shrink();
        final baseScaler = MediaQuery.textScalerOf(context);
        final currentFactor = baseScaler.scale(16.0) / 16.0;
        final scaled = largeFont
            ? MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(math.max(1.15, currentFactor)),
                ),
                child: content,
              )
            : content;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: scaled,
        );
      },
      home: homeOverride ?? const SplashOnboardingScreen(),
    );
  }
}
