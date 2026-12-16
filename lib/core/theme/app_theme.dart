import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// Selectable color theme presets for Smart Mark Scan.
enum AppColorPalette {
  royalBlue(
    label: 'Royal Blue',
    primary: Color(0xFF1D4ED8),
    accent: Color(0xFF10B981),
  ),
  telegramSky(
    label: 'Telegram Blue',
    primary: Color(0xFF2AABEE),
    accent: Color(0xFF229ED9),
  ),
  blinkitFresh(
    label: 'Blinkit Fresh',
    primary: Color(0xFF0C831F),
    accent: Color(0xFFF8CB46),
  ),
  tealAmber(
    label: 'Deep Teal',
    primary: Color(0xFF0F766E),
    accent: Color(0xFFF59E0B),
  ),
  indigoCoral(
    label: 'Indigo',
    primary: Color(0xFF4338CA),
    accent: Color(0xFFF43F5E),
  ),
  violetMint(
    label: 'Violet',
    primary: Color(0xFF6D28D9),
    accent: Color(0xFF14B8A6),
  ),
  forestGold(
    label: 'Emerald',
    primary: Color(0xFF15803D),
    accent: Color(0xFFEAB308),
  );

  final String label;
  final Color primary;
  final Color accent;

  const AppColorPalette({
    required this.label,
    required this.primary,
    required this.accent,
  });
}

/// Optional user-defined dual colors (Primary + Accent) overriding preset palettes.
class CustomThemeColors {
  final Color primary;
  final Color accent;

  const CustomThemeColors({
    required this.primary,
    required this.accent,
  });
}

/// Design tokens inspired by Flipkart (clarity & trust), Blinkit (speed & bold CTAs),
/// Swiggy (friendly 16px cards & progress rings), and Telegram (clean smooth settings).
class AppTheme {
  AppTheme._();

  static Color? tryParseHexColor(String raw) {
    var cleaned = raw.trim().toUpperCase();
    if (cleaned.startsWith('#')) cleaned = cleaned.substring(1);
    if (cleaned.length == 8 && cleaned.startsWith('FF')) {
      cleaned = cleaned.substring(2);
    }
    if (RegExp(r'^[0-9A-F]{3}$').hasMatch(cleaned)) {
      cleaned = cleaned.split('').map((c) => '$c$c').join();
    }
    if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(cleaned)) return null;
    return Color(int.parse('FF$cleaned', radix: 16));
  }

  static String toHexString(Color color) {
    final rgb = color.toARGB32() & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  // Default primary + accent constants
  static const Color primary = Color(0xFF1D4ED8); // Royal Trust Blue
  static const Color accent = Color(0xFF10B981); // Crisp Verification Emerald
  static const Color danger = Color(0xFFDC2626); // Low-confidence & alert red
  static const Color warning = Color(0xFFD97706);

  // 8px spacing grid
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;
  static const double s32 = 32;

  static const double cardRadius = 16;

  static ThemeData light({
    AppColorPalette palette = AppColorPalette.royalBlue,
    CustomThemeColors? customColors,
  }) {
    final primaryCol = customColors?.primary ?? palette.primary;
    final accentCol = customColors?.accent ?? palette.accent;
    final onPrimaryCol =
        ThemeData.estimateBrightnessForColor(primaryCol) == Brightness.dark
            ? Colors.white
            : const Color(0xFF0F172A);
    final onAccentCol =
        ThemeData.estimateBrightnessForColor(accentCol) == Brightness.dark
            ? Colors.white
            : const Color(0xFF0F172A);
    final lightPrimaryContainer = Color.lerp(Colors.white, primaryCol, 0.14)!;
    final lightSecondaryContainer = Color.lerp(Colors.white, accentCol, 0.16)!;
    final scheme = ColorScheme.light(
      primary: primaryCol,
      onPrimary: onPrimaryCol,
      primaryContainer: lightPrimaryContainer,
      onPrimaryContainer: contrastInkOn(lightPrimaryContainer),
      secondary: accentCol,
      onSecondary: onAccentCol,
      secondaryContainer: lightSecondaryContainer,
      onSecondaryContainer: contrastInkOn(lightSecondaryContainer),
      error: danger,
      onError: Colors.white,
      surface: const Color(0xFFFFFFFF),
      onSurface: const Color(0xFF0F172A),
      surfaceContainerHighest: const Color(0xFFF1F5F9),
      outlineVariant: const Color(0xFFE2E8F0),
    );
    return _buildTheme(scheme, const Color(0xFFF3F6FA), Brightness.light);
  }

  /// Adapts any palette color cleanly for dark surfaces by preserving saturation
  /// and ensuring sufficient luminance on `#17212B` cards without washing out.
  static Color adaptForDark(Color color) {
    var hsl = HSLColor.fromColor(color);
    hsl = hsl
        .withLightness(hsl.lightness.clamp(0.54, 0.68))
        .withSaturation((hsl.saturation * 1.04).clamp(0.0, 1.0));
    var out = hsl.toColor();
    var step = 0;
    while (out.computeLuminance() < 0.20 && step < 5) {
      step++;
      hsl = hsl.withLightness((hsl.lightness + 0.06).clamp(0.0, 0.78));
      out = hsl.toColor();
    }
    return out;
  }

  static Color contrastInkOn(Color background) {
    return ThemeData.estimateBrightnessForColor(background) == Brightness.dark
        ? Colors.white
        : const Color(0xFF0B1120);
  }

  static ThemeData dark({
    AppColorPalette palette = AppColorPalette.royalBlue,
    CustomThemeColors? customColors,
  }) {
    final basePrimary = customColors?.primary ?? palette.primary;
    final baseAccent = customColors?.accent ?? palette.accent;
    final darkPrimary = adaptForDark(basePrimary);
    final darkAccent = adaptForDark(baseAccent);

    const bg = Color(0xFF0E1621); // Telegram Midnight Slate
    const cardSurface = Color(0xFF17212B);
    final primaryContainer = Color.lerp(cardSurface, darkPrimary, 0.24)!;
    final secondaryContainer = Color.lerp(cardSurface, darkAccent, 0.22)!;

    final scheme = ColorScheme.dark(
      primary: darkPrimary,
      onPrimary: contrastInkOn(darkPrimary),
      primaryContainer: primaryContainer,
      onPrimaryContainer: Color.lerp(darkPrimary, Colors.white, 0.72)!,
      secondary: darkAccent,
      onSecondary: contrastInkOn(darkAccent),
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: Color.lerp(darkAccent, Colors.white, 0.72)!,
      error: const Color(0xFFF87171),
      onError: const Color(0xFF2D0A0A),
      surface: cardSurface,
      onSurface: const Color(0xFFF1F5F9),
      onSurfaceVariant: const Color(0xFF94A3B8),
      surfaceContainerLowest: const Color(0xFF0B121B),
      surfaceContainerLow: const Color(0xFF141D28),
      surfaceContainer: const Color(0xFF1B2632),
      surfaceContainerHigh: const Color(0xFF22303F),
      surfaceContainerHighest: const Color(0xFF2A3A4B),
      outline: const Color(0xFF475569),
      outlineVariant: const Color(0xFF2C3E50),
    );
    return _buildTheme(scheme, bg, Brightness.dark);
  }

  static ThemeData _buildTheme(
    ColorScheme scheme,
    Color scaffoldBg,
    Brightness brightness,
  ) {
    final baseText = brightness == Brightness.light
        ? Typography.material2021().black
        : Typography.material2021().white;
    final textTheme = baseText.copyWith(
      headlineMedium: baseText.headlineMedium?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: scheme.onSurface,
      ),
      titleLarge: baseText.titleLarge?.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        color: scheme.onSurface,
      ),
      titleMedium: baseText.titleMedium?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      bodyMedium: baseText.bodyMedium?.copyWith(
        fontSize: 14,
        height: 1.4,
        color: scheme.onSurface,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: s16, vertical: 2),
        iconColor: scheme.onSurface.withValues(alpha: 0.72),
        titleTextStyle: textTheme.bodyLarge?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        subtitleTextStyle: textTheme.bodySmall?.copyWith(
          fontSize: 12.5,
          color: scheme.onSurface.withValues(alpha: 0.62),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.48),
        thickness: 0.8,
        space: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surface,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 46),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.72),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: brightness == Brightness.dark
            ? scheme.surfaceContainerHigh.withValues(alpha: 0.68)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.36),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: s16,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.58),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.58),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 62,
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        indicatorColor: scheme.primary.withValues(alpha: 0.11),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 23,
            color: selected
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.58),
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.64),
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: scheme.onSurface.withValues(alpha: 0.24),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: brightness == Brightness.dark
            ? scheme.surfaceContainerHigh
            : const Color(0xFF1E293B),
        contentTextStyle: TextStyle(
          color: scheme.onSurface == const Color(0xFF0F172A)
              ? Colors.white
              : scheme.onSurface,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      chipTheme: () {
        final selectedFg = contrastInkOn(scheme.primaryContainer);
        return ChipThemeData(
          backgroundColor: brightness == Brightness.dark
              ? scheme.surfaceContainer
              : null,
          selectedColor: scheme.primaryContainer,
          checkmarkColor: selectedFg,
          labelStyle: TextStyle(
            color: scheme.onSurface,
            fontWeight: FontWeight.w500,
          ),
          secondaryLabelStyle: TextStyle(
            color: selectedFg,
            fontWeight: FontWeight.w700,
          ),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.65),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        );
      }(),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }

  /// Resolves an Excel font family name (`Times New Roman`, `Calibri`,
  /// `Consolas`, `Impact`, `Comic Sans MS`, `NotoSans`, `NotoSansTamil`, etc.)
  /// to a distinct Flutter [TextStyle] with bundled Tamil & Latin fallbacks.
  static TextStyle excelTextStyleFor(
    String? excelFontFamily, {
    double? fontSize,
    FontWeight? fontWeight,
    FontStyle? fontStyle,
    bool underline = false,
    Color? color,
  }) {
    final f = (excelFontFamily ?? '').trim().toLowerCase();
    String? flutterFamily;
    double? letterSpacing;
    List<FontFeature>? features;
    FontWeight? resolvedWeight = fontWeight;

    if (f.contains('tamil')) {
      flutterFamily = 'NotoSansTamil';
    } else if (f.contains('notosans') || f == 'noto sans') {
      flutterFamily = 'NotoSans';
    } else if (f.contains('mono') ||
        f.contains('consolas') ||
        f.contains('courier') ||
        f.contains('lucida console')) {
      flutterFamily = 'monospace';
      features = const [FontFeature.tabularFigures()];
    } else if (f.contains('times') ||
        f.contains('georgia') ||
        f.contains('cambria') ||
        f.contains('garamond') ||
        f.contains('palatino') ||
        f.contains('book antiqua') ||
        f.contains('serif')) {
      flutterFamily = 'serif';
    } else if (f.contains('comic')) {
      flutterFamily = 'casual';
    } else if (f.contains('impact')) {
      flutterFamily = 'sans-serif-condensed';
      letterSpacing = 0.45;
      resolvedWeight ??= FontWeight.w800;
    } else if (f.contains('arial') || f.contains('helvetica')) {
      flutterFamily = 'sans-serif';
    } else if (f.contains('century')) {
      flutterFamily = 'sans-serif-light';
      letterSpacing = 0.2;
    } else if (f.contains('verdana') || f.contains('tahoma')) {
      flutterFamily = 'NotoSans';
      letterSpacing = 0.25;
    }

    return TextStyle(
      fontFamily: flutterFamily,
      fontFamilyFallback: const ['NotoSans', 'NotoSansTamil'],
      fontSize: fontSize,
      fontWeight: resolvedWeight,
      fontStyle: fontStyle,
      letterSpacing: letterSpacing,
      fontFeatures: features,
      decoration: underline ? TextDecoration.underline : TextDecoration.none,
      color: color,
    );
  }
}
