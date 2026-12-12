import 'package:flutter/material.dart';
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
    final largeFont = ref.watch(
      appSettingsProvider.select((s) => s.largeFontAccessibility),
    );

    return MaterialApp(
      title: 'Smart Mark Scan',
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
      theme: AppTheme.light(palette: palette),
      darkTheme: AppTheme.dark(palette: palette),
      builder: (context, child) {
        if (!largeFont || child == null) {
          return child ?? const SizedBox.shrink();
        }
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: const TextScaler.linear(1.15)),
          child: child,
        );
      },
      home: homeOverride ?? const SplashOnboardingScreen(),
    );
  }
}
