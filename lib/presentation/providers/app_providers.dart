import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/app_theme.dart';
import '../../data/datasources/local_database.dart';
import '../../data/repositories/local_storage_repository.dart';
import '../../data/repositories/sync_backup_repository.dart';
import '../../data/services/ai_vision_ocr_service.dart';
import '../../data/services/auth_security_service.dart';
import '../../data/services/document_import_service.dart';
import '../../data/services/excel_automation_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../../data/services/google_sheets_service.dart';
import '../../data/services/image_processing_service.dart';
import '../../data/services/ocr_service.dart';
import '../../data/services/pdf_report_service.dart';
import '../../data/services/permission_service.dart';
import '../../data/services/sheet_access_service.dart';
import '../../data/services/table_detector_service.dart';
import '../../data/services/tts_voice_service.dart';
import '../../data/services/voice_entry_service.dart';
import '../../domain/entities/document_packs.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/sheet_share_link.dart';
import '../../domain/entities/templates.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/services/validation_engine.dart';
import '../../data/services/sheet_copilot_service.dart';

// ---------------------------------------------------------------------------
// Core Service Providers
// ---------------------------------------------------------------------------

final localDatabaseProvider = Provider<LocalDatabase>((ref) {
  return LocalDatabase();
});

final storageRepositoryProvider = Provider<LocalStorageRepository>((ref) {
  return SqliteStorageRepository(ref.watch(localDatabaseProvider));
});

final authSecurityServiceProvider = Provider<AuthSecurityService>((ref) {
  return AuthSecurityService();
});

final validationEngineProvider = Provider<ValidationEngine>((ref) {
  return ValidationEngine();
});

final imageProcessingServiceProvider = Provider<ImageProcessingService>((ref) {
  return ImageProcessingService(ref.watch(authSecurityServiceProvider));
});

final tableDetectorServiceProvider = Provider<TableDetectorService>((ref) {
  return TableDetectorService();
});

final ocrServiceProvider = Provider<OcrService>((ref) {
  return OcrService(ref.watch(validationEngineProvider));
});

final aiVisionOcrServiceProvider = Provider<AiVisionOcrService>((ref) {
  return AiVisionOcrService(ref.watch(authSecurityServiceProvider));
});

final excelServiceProvider = Provider<ExcelService>((ref) {
  return ExcelService();
});

final documentImportServiceProvider = Provider<DocumentImportService>((ref) {
  return const DocumentImportService();
});

final excelAutomationServiceProvider = Provider<ExcelAutomationService>((ref) {
  return ExcelAutomationService(ref.watch(excelServiceProvider));
});

final voiceEntryServiceProvider = Provider<VoiceEntryService>((ref) {
  return VoiceEntryService(
    permissionService: ref.watch(permissionServiceProvider),
  );
});

final sheetCopilotServiceProvider = Provider<SheetCopilotService>((ref) {
  return SheetCopilotService(ref.watch(aiVisionOcrServiceProvider));
});

final googleSheetsServiceProvider = Provider<GoogleSheetsService>((ref) {
  return GoogleSheetsService(
    ref.watch(excelServiceProvider),
    ref.watch(authSecurityServiceProvider),
  );
});

final googleAuthServiceProvider = Provider<GoogleAuthService>((ref) {
  return GoogleAuthService(ref.watch(authSecurityServiceProvider));
});

final sheetAccessServiceProvider = Provider<SheetAccessService>((ref) {
  return SheetAccessService(ref.watch(authSecurityServiceProvider));
});

final pdfReportServiceProvider = Provider<PdfReportService>((ref) {
  return PdfReportService();
});

final ttsVoiceServiceProvider = Provider<TtsVoiceService>((ref) {
  return TtsVoiceService();
});

final permissionServiceProvider = Provider<PermissionService>((ref) {
  return PermissionService();
});

final syncBackupRepositoryProvider = Provider<SyncBackupRepository>((ref) {
  final googleAuth = ref.watch(googleAuthServiceProvider);
  return SyncBackupRepository(
    ref.watch(storageRepositoryProvider),
    ref.watch(authSecurityServiceProvider),
    onRefreshGoogleToken: (expired) => googleAuth.getValidAccessToken(
      forceRefreshAfter401: true,
      expiredToken: expired,
    ),
  );
});

// ---------------------------------------------------------------------------
// App Preferences: Persisted Theme, Locale, Brand PDF & Scanner Settings
// ---------------------------------------------------------------------------

Future<void> _persistPreferencesPatch(
  Ref ref,
  Map<String, dynamic> patch,
) async {
  final sec = ref.read(authSecurityServiceProvider);
  final existing = <String, dynamic>{};
  try {
    final raw = await sec.readAppPreferencesJson();
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        existing.addAll(decoded);
      }
    }
  } catch (_) {}
  existing.addAll(patch);
  await sec.saveAppPreferencesJson(jsonEncode(existing));
}

class LocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() => const Locale('en');

  void hydrateLocale(Locale locale) => state = locale;

  void setLocale(Locale locale) {
    state = locale;
    _persistPreferencesPatch(ref, {'locale': locale.languageCode});
  }

  void toggleLanguage() {
    setLocale(
      state.languageCode == 'en' ? const Locale('ta') : const Locale('en'),
    );
  }
}

final localeProvider = NotifierProvider<LocaleNotifier, Locale>(
  LocaleNotifier.new,
);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.light;

  void hydrateThemeMode(ThemeMode mode) => state = mode;

  void setThemeMode(ThemeMode mode) {
    state = mode;
    _persistPreferencesPatch(ref, {'themeMode': mode.name});
  }

  void toggle() {
    setThemeMode(state == ThemeMode.light ? ThemeMode.dark : ThemeMode.light);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ColorPaletteNotifier extends Notifier<AppColorPalette> {
  @override
  AppColorPalette build() => AppColorPalette.royalBlue;

  void hydratePalette(AppColorPalette palette) => state = palette;

  void setPalette(AppColorPalette palette) {
    state = palette;
    ref.read(customThemeColorsProvider.notifier).clearCustomColors();
    _persistPreferencesPatch(ref, {
      'palette': palette.name,
      'customPrimaryHex': null,
      'customAccentHex': null,
    });
  }
}

final colorPaletteProvider =
    NotifierProvider<ColorPaletteNotifier, AppColorPalette>(
  ColorPaletteNotifier.new,
);

class CustomThemeColorsNotifier extends Notifier<CustomThemeColors?> {
  @override
  CustomThemeColors? build() => null;

  void hydrate(CustomThemeColors? colors) => state = colors;

  void clearCustomColors() => state = null;

  void setCustomColors({required Color primary, required Color accent}) {
    state = CustomThemeColors(primary: primary, accent: accent);
    _persistPreferencesPatch(ref, {
      'customPrimaryHex': AppTheme.toHexString(primary),
      'customAccentHex': AppTheme.toHexString(accent),
    });
  }
}

final customThemeColorsProvider =
    NotifierProvider<CustomThemeColorsNotifier, CustomThemeColors?>(
  CustomThemeColorsNotifier.new,
);

class BrandReportNotifier extends Notifier<BrandReportConfig> {
  @override
  BrandReportConfig build() => const BrandReportConfig();

  void hydrate(BrandReportConfig cfg) => state = cfg;

  Future<void> updateConfig(BrandReportConfig cfg) async {
    state = cfg;
    await ref
        .read(authSecurityServiceProvider)
        .saveBrandReportConfigJson(jsonEncode(cfg.toJson()));
  }
}

final brandReportConfigProvider =
    NotifierProvider<BrandReportNotifier, BrandReportConfig>(
  BrandReportNotifier.new,
);

class AppSettingsState {
  final bool autoVoiceConfirm;
  final bool autoCaptureDefault;
  final bool skipPopupQuickConvert;
  final bool darkHallDefault;
  final bool autoFixLowLight;
  final bool encryptProofImages;
  final bool autoSyncOnWifi;
  final bool largeFontAccessibility;
  final bool useAiVisionOcr;
  final ExcelFormattingOptions excelFormatting;

  const AppSettingsState({
    this.autoVoiceConfirm = false,
    this.autoCaptureDefault = false,
    this.skipPopupQuickConvert = false,
    this.darkHallDefault = false,
    this.autoFixLowLight = true,
    this.encryptProofImages = true,
    this.autoSyncOnWifi = true,
    this.largeFontAccessibility = false,
    this.useAiVisionOcr = true,
    this.excelFormatting = const ExcelFormattingOptions(),
  });

  AppSettingsState copyWith({
    bool? autoVoiceConfirm,
    bool? autoCaptureDefault,
    bool? skipPopupQuickConvert,
    bool? darkHallDefault,
    bool? autoFixLowLight,
    bool? encryptProofImages,
    bool? autoSyncOnWifi,
    bool? largeFontAccessibility,
    bool? useAiVisionOcr,
    ExcelFormattingOptions? excelFormatting,
  }) {
    return AppSettingsState(
      autoVoiceConfirm: autoVoiceConfirm ?? this.autoVoiceConfirm,
      autoCaptureDefault: autoCaptureDefault ?? this.autoCaptureDefault,
      skipPopupQuickConvert:
          skipPopupQuickConvert ?? this.skipPopupQuickConvert,
      darkHallDefault: darkHallDefault ?? this.darkHallDefault,
      autoFixLowLight: autoFixLowLight ?? this.autoFixLowLight,
      encryptProofImages: encryptProofImages ?? this.encryptProofImages,
      autoSyncOnWifi: autoSyncOnWifi ?? this.autoSyncOnWifi,
      largeFontAccessibility:
          largeFontAccessibility ?? this.largeFontAccessibility,
      useAiVisionOcr: useAiVisionOcr ?? this.useAiVisionOcr,
      excelFormatting: excelFormatting ?? this.excelFormatting,
    );
  }
}

class AppSettingsNotifier extends Notifier<AppSettingsState> {
  @override
  AppSettingsState build() => const AppSettingsState();

  void hydrate(AppSettingsState loaded) => state = loaded;

  void _persistSettings() {
    _persistPreferencesPatch(ref, {
      'autoVoiceConfirm': state.autoVoiceConfirm,
      'autoCaptureDefault': state.autoCaptureDefault,
      'skipPopupQuickConvert': state.skipPopupQuickConvert,
      'darkHallDefault': state.darkHallDefault,
      'autoFixLowLight': state.autoFixLowLight,
      'encryptProofImages': state.encryptProofImages,
      'autoSyncOnWifi': state.autoSyncOnWifi,
      'largeFontAccessibility': state.largeFontAccessibility,
      'useAiVisionOcr': state.useAiVisionOcr,
    });
  }

  void setAutoVoiceConfirm(bool v) {
    state = state.copyWith(autoVoiceConfirm: v);
    _persistSettings();
  }

  void setAutoCaptureDefault(bool v) {
    state = state.copyWith(autoCaptureDefault: v);
    _persistSettings();
  }

  void setSkipPopupQuickConvert(bool v) {
    state = state.copyWith(skipPopupQuickConvert: v);
    _persistSettings();
  }

  void setDarkHallDefault(bool v) {
    state = state.copyWith(darkHallDefault: v);
    _persistSettings();
  }

  void setAutoFixLowLight(bool v) {
    state = state.copyWith(autoFixLowLight: v);
    _persistSettings();
  }

  void setEncryptProofImages(bool v) {
    state = state.copyWith(encryptProofImages: v);
    _persistSettings();
  }

  void setAutoSyncOnWifi(bool v) {
    state = state.copyWith(autoSyncOnWifi: v);
    _persistSettings();
  }

  void setLargeFontAccessibility(bool v) {
    state = state.copyWith(largeFontAccessibility: v);
    _persistSettings();
  }

  void setUseAiVisionOcr(bool v) {
    state = state.copyWith(useAiVisionOcr: v);
    _persistSettings();
  }

  void setExcelFormatting(ExcelFormattingOptions opts) =>
      state = state.copyWith(excelFormatting: opts);
}

final appSettingsProvider =
    NotifierProvider<AppSettingsNotifier, AppSettingsState>(
  AppSettingsNotifier.new,
);

// ---------------------------------------------------------------------------
// Auth & Navigation State
// ---------------------------------------------------------------------------

class AuthState {
  final User? user;
  final bool isLoading;
  final bool biometricLockEnabled;
  final bool isAppLocked;
  final bool isPromptingBiometric;
  final String? errorMessage;

  const AuthState({
    this.user,
    this.isLoading = false,
    this.biometricLockEnabled = false,
    this.isAppLocked = false,
    this.isPromptingBiometric = false,
    this.errorMessage,
  });

  bool get isAuthenticated => user != null;

  AuthState copyWith({
    User? user,
    bool? isLoading,
    bool? biometricLockEnabled,
    bool? isAppLocked,
    bool? isPromptingBiometric,
    String? errorMessage,
  }) {
    return AuthState(
      user: user ?? this.user,
      isLoading: isLoading ?? this.isLoading,
      biometricLockEnabled: biometricLockEnabled ?? this.biometricLockEnabled,
      isAppLocked: isAppLocked ?? this.isAppLocked,
      isPromptingBiometric: isPromptingBiometric ?? this.isPromptingBiometric,
      errorMessage: errorMessage,
    );
  }
}

class AuthNotifier extends Notifier<AuthState> {
  @override
  AuthState build() => const AuthState();

  Future<void> _hydratePersistedPreferences(AuthSecurityService sec) async {
    try {
      final raw = await sec.readAppPreferencesJson();
      if (raw != null && raw.isNotEmpty) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final locCode = m['locale'] as String?;
        if (locCode != null && locCode.isNotEmpty) {
          ref.read(localeProvider.notifier).hydrateLocale(Locale(locCode));
        }
        final themeStr = m['themeMode'] as String?;
        if (themeStr != null) {
          ref.read(themeModeProvider.notifier).hydrateThemeMode(
                ThemeMode.values.firstWhere(
                  (t) => t.name == themeStr,
                  orElse: () => ThemeMode.light,
                ),
              );
        }
        final palStr = m['palette'] as String?;
        if (palStr != null) {
          ref.read(colorPaletteProvider.notifier).hydratePalette(
                AppColorPalette.values.firstWhere(
                  (p) => p.name == palStr,
                  orElse: () => AppColorPalette.royalBlue,
                ),
              );
        }
        final customP = m['customPrimaryHex'] as String?;
        final customA = m['customAccentHex'] as String?;
        if (customP != null && customA != null) {
          final cP = AppTheme.tryParseHexColor(customP);
          final cA = AppTheme.tryParseHexColor(customA);
          if (cP != null && cA != null) {
            ref
                .read(customThemeColorsProvider.notifier)
                .hydrate(CustomThemeColors(primary: cP, accent: cA));
          }
        }
        final cur = ref.read(appSettingsProvider);
        ref.read(appSettingsProvider.notifier).hydrate(
              cur.copyWith(
                autoVoiceConfirm: m['autoVoiceConfirm'] as bool? ?? cur.autoVoiceConfirm,
                autoCaptureDefault: m['autoCaptureDefault'] as bool? ?? cur.autoCaptureDefault,
                skipPopupQuickConvert: m['skipPopupQuickConvert'] as bool? ?? cur.skipPopupQuickConvert,
                darkHallDefault: m['darkHallDefault'] as bool? ?? cur.darkHallDefault,
                autoFixLowLight: m['autoFixLowLight'] as bool? ?? cur.autoFixLowLight,
                encryptProofImages: m['encryptProofImages'] as bool? ?? cur.encryptProofImages,
                autoSyncOnWifi: m['autoSyncOnWifi'] as bool? ?? cur.autoSyncOnWifi,
                largeFontAccessibility: m['largeFontAccessibility'] as bool? ?? cur.largeFontAccessibility,
                useAiVisionOcr: m['useAiVisionOcr'] as bool? ?? cur.useAiVisionOcr,
              ),
            );
      }
      final rawBrand = await sec.readBrandReportConfigJson();
      if (rawBrand != null && rawBrand.isNotEmpty) {
        ref.read(brandReportConfigProvider.notifier).hydrate(
              BrandReportConfig.fromJson(
                jsonDecode(rawBrand) as Map<String, dynamic>,
              ),
            );
      }
    } catch (_) {}
  }

  Future<void> restoreSession() async {
    final storage = ref.read(storageRepositoryProvider);
    await storage.initialize();
    final sec = ref.read(authSecurityServiceProvider);
    await _hydratePersistedPreferences(sec);
    final existing = await sec.getCurrentUser();
    final lockEnabled = await sec.isBiometricLockEnabled();
    if (existing != null) {
      state = AuthState(
        user: existing,
        biometricLockEnabled: lockEnabled,
        isAppLocked: lockEnabled,
      );
    } else {
      state = state.copyWith(biometricLockEnabled: lockEnabled);
    }
  }

  Future<bool> loginOffline({
    required String name,
    String email = '',
  }) async {
    final lockEnabled = state.biometricLockEnabled;
    state = AuthState(
      isLoading: true,
      biometricLockEnabled: lockEnabled,
    );
    await ref.read(storageRepositoryProvider).initialize();
    final user = await ref.read(authSecurityServiceProvider).loginUser(
          name: name,
          email: email,
          role: Role.owner,
        );
    state = AuthState(
      user: user,
      biometricLockEnabled: lockEnabled,
      isAppLocked: false,
    );
    return true;
  }

  Future<void> loginWithGoogleSession(GoogleAccountSession session) async {
    final lockEnabled = state.biometricLockEnabled;
    await ref.read(storageRepositoryProvider).initialize();
    final user = await ref.read(authSecurityServiceProvider).loginUser(
          name: session.displayName ?? session.email.split('@').first,
          email: session.email,
          role: Role.owner,
        );
    state = AuthState(
      user: user,
      biometricLockEnabled: lockEnabled,
      isAppLocked: false,
    );
  }

  Future<BiometricAuthOutcome> unlockWithBiometric(String reason) async {
    state = state.copyWith(isPromptingBiometric: true);
    final sec = ref.read(authSecurityServiceProvider);
    final outcome = await sec.authenticateBiometricDetailed(reason);
    if (outcome.isSuccess) {
      await sec.resetPinAttempts();
    }
    state = state.copyWith(
      isPromptingBiometric: false,
      isAppLocked: outcome.isSuccess ? false : state.isAppLocked,
    );
    return outcome;
  }

  Future<({bool ok, int remainingAttempts, int lockoutSeconds})> unlockWithPin(
    String pin,
  ) async {
    final result =
        await ref.read(authSecurityServiceProvider).verifyPinWithLockout(pin);
    if (result.ok) {
      state = state.copyWith(isAppLocked: false);
    }
    return result;
  }

  void lockAppIfEnabled() {
    if (state.isAuthenticated &&
        state.biometricLockEnabled &&
        !state.isPromptingBiometric) {
      state = state.copyWith(isAppLocked: true);
    }
  }

  Future<void> setBiometricLockEnabled(bool enabled) async {
    await ref.read(authSecurityServiceProvider).setBiometricLockEnabled(enabled);
    state = state.copyWith(biometricLockEnabled: enabled);
  }

  Future<void> logout() async {
    await ref.read(authSecurityServiceProvider).logout();
    try {
      await ref.read(googleAuthServiceProvider).signOut();
    } catch (_) {}
    await ref.read(googleSheetsServiceProvider).disconnect();
    ref.read(workspaceProvider.notifier).resetForLogout();
    state = AuthState(biometricLockEnabled: state.biometricLockEnabled);
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);

class NavIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setIndex(int idx) => state = idx;
}

final navIndexProvider = NotifierProvider<NavIndexNotifier, int>(
  NavIndexNotifier.new,
);

// ---------------------------------------------------------------------------
// Workspace Data & Active Scan-to-Sheet State
// ---------------------------------------------------------------------------

class ScanWorkspaceState {
  final bool isLoading;
  final List<ScanSession> sessions;
  final List<ScanSession> trashedSessions;
  final ScanSession? activeSession;
  final List<ScanResult> activeSessionResults;
  final List<AreaTemplate> areaTemplates;
  final List<TableTemplate> tableTemplates;
  final List<AuditEntry> auditEntries;
  final int pendingSyncCount;
  final NormalizedRect selectedArea;
  final DetectedTableGrid activeTableGrid;
  final ExcelWorkbookPreview? excelPreview;
  final GoogleExcelAccountConfig? googleExcelConfig;
  final GoogleAccountSession? googleAccount;
  final SheetAccessPolicy? activeSheetPolicy;
  final String? statusBanner;
  final String? incomingSharedFilePath;

  const ScanWorkspaceState({
    this.isLoading = true,
    this.sessions = const [],
    this.trashedSessions = const [],
    this.activeSession,
    this.activeSessionResults = const [],
    this.areaTemplates = const [],
    this.tableTemplates = const [],
    this.auditEntries = const [],
    this.pendingSyncCount = 0,
    this.selectedArea = NormalizedRect.defaultTableBox,
    this.activeTableGrid = const DetectedTableGrid(
      rowDividers: [0.08, 0.25, 0.42, 0.59, 0.76, 0.92],
      colDividers: [0.06, 0.34, 0.72, 0.94],
      cells: [],
      cellConfidences: [],
    ),
    this.excelPreview,
    this.googleExcelConfig,
    this.googleAccount,
    this.activeSheetPolicy,
    this.statusBanner,
    this.incomingSharedFilePath,
  });

  bool canEditFor(User? user) =>
      activeSheetPolicy?.canEdit(
        user,
        activeGoogleEmail: googleAccount?.email,
      ) ??
      true;

  bool canManagePolicyFor(User? user) =>
      activeSheetPolicy?.canManagePolicy(
        user,
        activeGoogleEmail: googleAccount?.email,
      ) ??
      true;

  ScanWorkspaceState copyWith({
    bool? isLoading,
    List<ScanSession>? sessions,
    List<ScanSession>? trashedSessions,
    ScanSession? activeSession,
    bool clearActiveSession = false,
    List<ScanResult>? activeSessionResults,
    List<AreaTemplate>? areaTemplates,
    List<TableTemplate>? tableTemplates,
    List<AuditEntry>? auditEntries,
    int? pendingSyncCount,
    NormalizedRect? selectedArea,
    DetectedTableGrid? activeTableGrid,
    ExcelWorkbookPreview? excelPreview,
    bool clearExcelPreview = false,
    GoogleExcelAccountConfig? googleExcelConfig,
    bool clearGoogleExcelConfig = false,
    GoogleAccountSession? googleAccount,
    bool clearGoogleAccount = false,
    SheetAccessPolicy? activeSheetPolicy,
    String? statusBanner,
    bool clearStatusBanner = false,
    String? incomingSharedFilePath,
    bool clearIncomingSharedFilePath = false,
  }) {
    return ScanWorkspaceState(
      isLoading: isLoading ?? this.isLoading,
      sessions: sessions ?? this.sessions,
      trashedSessions: trashedSessions ?? this.trashedSessions,
      activeSession:
          clearActiveSession ? null : (activeSession ?? this.activeSession),
      activeSessionResults: activeSessionResults ?? this.activeSessionResults,
      areaTemplates: areaTemplates ?? this.areaTemplates,
      tableTemplates: tableTemplates ?? this.tableTemplates,
      auditEntries: auditEntries ?? this.auditEntries,
      pendingSyncCount: pendingSyncCount ?? this.pendingSyncCount,
      selectedArea: selectedArea ?? this.selectedArea,
      activeTableGrid: activeTableGrid ?? this.activeTableGrid,
      excelPreview:
          clearExcelPreview ? null : (excelPreview ?? this.excelPreview),
      googleExcelConfig: clearGoogleExcelConfig
          ? null
          : (googleExcelConfig ?? this.googleExcelConfig),
      googleAccount:
          clearGoogleAccount ? null : (googleAccount ?? this.googleAccount),
      activeSheetPolicy: activeSheetPolicy ?? this.activeSheetPolicy,
      statusBanner:
          clearStatusBanner ? null : (statusBanner ?? this.statusBanner),
      incomingSharedFilePath: clearIncomingSharedFilePath
          ? null
          : (incomingSharedFilePath ?? this.incomingSharedFilePath),
    );
  }
}

class WorkspaceNotifier extends Notifier<ScanWorkspaceState> {
  final _uuid = const Uuid();
  bool _formattingLoaded = false;

  @override
  ScanWorkspaceState build() {
    return ScanWorkspaceState(
      activeTableGrid: TableDetectorService.defaultSampleGrid(),
    );
  }

  Future<void> _ensureFormattingLoaded(ExcelService excelSvc) async {
    if (_formattingLoaded) return;
    _formattingLoaded = true;
    try {
      final rawFmt =
          await ref.read(authSecurityServiceProvider).readExcelFormattingJson();
      if (rawFmt != null && rawFmt.isNotEmpty) {
        final opts = ExcelFormattingOptions.fromJson(
          jsonDecode(rawFmt) as Map<String, dynamic>,
        );
        excelSvc.defaultFormatting = opts;
        ref.read(appSettingsProvider.notifier).setExcelFormatting(opts);
      }
    } catch (_) {}
  }

  void resetForLogout() {
    state = ScanWorkspaceState(
      isLoading: false,
      activeTableGrid: TableDetectorService.defaultSampleGrid(),
    );
  }

  void setIncomingSharedFilePath(String? path) {
    if (path == null || path.trim().isEmpty) return;
    state = state.copyWith(incomingSharedFilePath: path.trim());
  }

  String? consumeIncomingSharedFilePath() {
    final p = state.incomingSharedFilePath;
    if (p != null) {
      state = state.copyWith(clearIncomingSharedFilePath: true);
    }
    return p;
  }

  Future<void> _cleanupSessionFilesOnDisk(
    ScanSession session,
    ExcelService excelSvc,
    LocalStorageRepository storage,
  ) async {
    try {
      final results = await storage.getResultsForSession(session.id);
      for (final r in results) {
        if (r.croppedImagePath.trim().isNotEmpty) {
          final f = File(r.croppedImagePath);
          if (await f.exists()) {
            await f.delete();
          }
        }
      }
    } catch (_) {}
    try {
      await excelSvc.deleteWorkbookFileIfManaged(session.excelFilePath);
    } catch (_) {}
  }

  Future<void> loadAll({
    bool skipGoogleSilentAuth = false,
    bool refreshExcelPreview = true,
  }) async {
    if (state.excelPreview == null && state.sessions.isEmpty) {
      state = state.copyWith(isLoading: true);
    }
    final storage = ref.read(storageRepositoryProvider);
    await storage.initialize();
    final excelSvc = ref.read(excelServiceProvider);
    await _ensureFormattingLoaded(excelSvc);

    // Purge trashed sheets older than 7 days and reclaim disk storage.
    try {
      final expired = await storage.purgeExpiredTrash();
      for (final s in expired) {
        await excelSvc.deleteWorkbookFileIfManaged(s.excelFilePath);
      }
    } catch (_) {}

    final currentUser = ref.read(authProvider).user;
    if (currentUser != null) {
      await storage.ensureStarterSessionForOwner(
        ownerId: currentUser.id,
        ownerName: currentUser.name,
      );
    }

    final listFutures = await Future.wait<dynamic>([
      currentUser != null
          ? storage.getSessionsForOwner(currentUser.id)
          : storage.getSessions(),
      currentUser != null
          ? storage.getTrashedSessionsForOwner(currentUser.id)
          : Future.value(const <ScanSession>[]),
      storage.getAreaTemplates(),
      storage.getTableTemplates(),
      storage.getAuditEntries(),
      storage.getPendingSyncItems(),
    ]);
    final sessions = listFutures[0] as List<ScanSession>;
    final trashedSessions = listFutures[1] as List<ScanSession>;
    final areaTemplates = listFutures[2] as List<AreaTemplate>;
    final tableTemplates = listFutures[3] as List<TableTemplate>;
    final audits = listFutures[4] as List<AuditEntry>;
    final pendingSync = listFutures[5] as List<SyncQueueItem>;

    final previousActiveId = state.activeSession?.id;
    var active = (previousActiveId != null &&
            sessions.any((s) => s.id == previousActiveId))
        ? sessions.firstWhere((s) => s.id == previousActiveId)
        : (sessions.isNotEmpty ? sessions.first : null);

    String starterExcelPath;
    try {
      starterExcelPath = await excelSvc.createStarterWorkbook(
        userFolderId: currentUser?.id,
      );
      if (active != null &&
          !active.excelFilePath.contains('/') &&
          !active.excelFilePath.contains('\\')) {
        active = active.copyWith(excelFilePath: starterExcelPath);
        await storage.saveSession(active);
      }
    } catch (_) {
      starterExcelPath = active?.excelFilePath ?? 'Quick_Scan_Sheet.xlsx';
    }

    final existingPreviewPath = state.excelPreview?.filePath;
    String targetWorkbookPath = starterExcelPath;
    String? preferredSheet;
    if (existingPreviewPath != null &&
        await File(existingPreviewPath).exists()) {
      targetWorkbookPath = existingPreviewPath;
      preferredSheet = state.excelPreview?.activeSheet;
    } else if (active != null && await File(active.excelFilePath).exists()) {
      targetWorkbookPath = active.excelFilePath;
      preferredSheet = active.sheetName;
    }

    ExcelWorkbookPreview? preview = state.excelPreview;
    if (refreshExcelPreview || preview == null) {
      try {
        preview = await excelSvc.inspectWorkbook(
          targetWorkbookPath,
          preferredSheet: preferredSheet,
        );
      } catch (_) {
        try {
          preview = await excelSvc.inspectWorkbook(starterExcelPath);
        } catch (_) {
          preview = null;
        }
      }
    }

    final results = active == null
        ? <ScanResult>[]
        : await storage.getResultsForSession(active.id);
    var googleAccount = state.googleAccount;
    if (!skipGoogleSilentAuth && googleAccount == null) {
      try {
        googleAccount =
            await ref.read(googleAuthServiceProvider).tryAutoSilentSignIn();
      } catch (_) {
        googleAccount = null;
      }
    }
    var googleCfg = await ref.read(googleSheetsServiceProvider).loadSavedConfig();
    if (googleCfg != null &&
        googleAccount != null &&
        googleAccount.accessToken.isNotEmpty &&
        googleCfg.accessToken != googleAccount.accessToken) {
      googleCfg = googleCfg.copyWith(accessToken: googleAccount.accessToken);
      await ref.read(googleSheetsServiceProvider).saveConfig(googleCfg);
    }
    final activePath = preview?.filePath ?? active?.excelFilePath ?? starterExcelPath;
    final policy = await _resolvePolicyFor(
      excelFilePath: activePath,
      sheetLabel: preview?.fileName ?? activePath,
      googleCfg: googleCfg,
    );

    state = state.copyWith(
      isLoading: false,
      sessions: sessions,
      trashedSessions: trashedSessions,
      activeSession: active,
      clearActiveSession: active == null,
      activeSessionResults: results,
      areaTemplates: areaTemplates,
      tableTemplates: tableTemplates,
      auditEntries: audits,
      pendingSyncCount: pendingSync.length,
      excelPreview: preview,
      googleExcelConfig: googleCfg,
      googleAccount: googleAccount,
      activeSheetPolicy: policy,
    );
  }

  Future<SheetAccessPolicy> _resolvePolicyFor({
    required String excelFilePath,
    required String sheetLabel,
    GoogleExcelAccountConfig? googleCfg,
  }) async {
    final user = ref.read(authProvider).user;
    final isGoogle =
        googleCfg != null && googleCfg.localMirrorPath == excelFilePath;
    final key = SheetAccessService.policyKeyFor(
      excelFilePath: excelFilePath,
      googleSpreadsheetId: isGoogle ? googleCfg.spreadsheetId : null,
    );
    return ref.read(sheetAccessServiceProvider).getOrCreatePolicy(
          sheetKey: key,
          sheetLabel: sheetLabel,
          currentUser: user,
          fallbackOwnerEmail: isGoogle ? googleCfg.googleEmail : null,
        );
  }

  Future<void> selectSession(ScanSession session) async {
    final storage = ref.read(storageRepositoryProvider);
    final excelSvc = ref.read(excelServiceProvider);
    var resolvedSession = session;
    if (!session.excelFilePath.contains('/') &&
        !session.excelFilePath.contains('\\')) {
      try {
        final starterPath = await excelSvc.createStarterWorkbook();
        resolvedSession = session.copyWith(excelFilePath: starterPath);
        await storage.saveSession(resolvedSession);
      } catch (_) {}
    }

    final results = await storage.getResultsForSession(resolvedSession.id);
    ExcelWorkbookPreview? preview = state.excelPreview;
    try {
      preview = await excelSvc.inspectWorkbook(
        resolvedSession.excelFilePath,
        preferredSheet: resolvedSession.sheetName,
      );
    } catch (_) {
      if (preview?.filePath != resolvedSession.excelFilePath) {
        preview = null;
      }
    }

    final policy = await _resolvePolicyFor(
      excelFilePath: resolvedSession.excelFilePath,
      sheetLabel: preview?.fileName ?? resolvedSession.excelFilePath,
      googleCfg: state.googleExcelConfig,
    );

    state = state.copyWith(
      activeSession: resolvedSession,
      activeSessionResults: results,
      excelPreview: preview,
      clearExcelPreview: preview == null,
      activeSheetPolicy: policy,
    );
  }

  Future<void> setSelectedArea(NormalizedRect rect) async {
    state = state.copyWith(selectedArea: rect);
  }

  Future<void> updateActiveMode(ScanMode mode) async {
    final current = state.activeSession;
    if (current == null) return;
    final updated = current.copyWith(
      mode: mode,
      updatedAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveSession(updated);
    final updatedSessions = [
      updated,
      ...state.sessions.where((s) => s.id != updated.id),
    ];
    state = state.copyWith(
      sessions: updatedSessions,
      activeSession: updated,
      selectedArea: mode == ScanMode.table
          ? NormalizedRect.defaultTableBox
          : NormalizedRect.defaultDocumentBox,
    );
  }

  Future<ScanSession> createOrActivateSession({
    required String title,
    required String excelFilePath,
    required String sheetName,
    required String targetColumn,
    String keyColumnLetter = 'A',
    required ColumnValueType valueType,
    required ScanMode mode,
  }) async {
    final user = ref.read(authProvider).user;
    final now = DateTime.now();
    final session = ScanSession(
      id: 'SES-${_uuid.v4().substring(0, 8).toUpperCase()}',
      title: title.trim().isEmpty ? 'Quick Scan Sheet' : title.trim(),
      excelFilePath: excelFilePath,
      sheetName: sheetName,
      targetColumn: targetColumn,
      keyColumnLetter: keyColumnLetter,
      valueType: valueType,
      mode: mode,
      scannedCount: 0,
      ownerId: user?.id ?? 'USR-LOCAL-01',
      ownerName: user?.name ?? 'User',
      isSynced: false,
      createdAt: now,
      updatedAt: now,
    );
    final storage = ref.read(storageRepositoryProvider);
    await storage.saveSession(session);
    final sessions = await storage.getSessions();
    state = state.copyWith(sessions: sessions, activeSession: session);
    await selectSession(session);
    return session;
  }

  /// Applies a ready-made [DocumentPack] (GST Invoice, Expense, Attendance,
  /// Business Card CRM, Inventory) to create a formatted workbook + session in 1 tap.
  Future<ExcelWorkbookPreview> createWorkbookFromDocumentPack(
    DocumentPack pack, {
    String? customTitle,
  }) async {
    final preview = await createNewSheetWorkbook(
      title: customTitle?.trim().isNotEmpty == true
          ? customTitle!.trim()
          : pack.title,
      sheetName: pack.defaultSheetName,
      headers: pack.headers,
    );
    final current = state.activeSession;
    if (current != null) {
      final firstNum = pack.columns.firstWhere(
        (c) => c.valueType == ColumnValueType.number,
        orElse: () => pack.columns.last,
      );
      final updated = current.copyWith(
        keyColumnLetter: pack.columns.first.excelColumnLetter,
        targetColumn: firstNum.excelColumnLetter,
        valueType: firstNum.valueType,
        mode: pack.defaultMode,
        updatedAt: DateTime.now(),
      );
      await ref.read(storageRepositoryProvider).saveSession(updated);
      state = state.copyWith(activeSession: updated);
    }
    return preview;
  }

  /// Creates a brand-new workbook (and creates a real Google Sheet if signed in
  /// with Google Drive/Sheets scope & online), then binds it as active!
  Future<ExcelWorkbookPreview> createNewSheetWorkbook({
    required String title,
    String sheetName = 'Sheet1',
    List<String> headers = const ['Column A', 'Column B', 'Column C'],
    List<List<String>> initialRows = const [],
    bool createOnGoogleIfSignedIn = true,
  }) async {
    final account = state.googleAccount;
    if (createOnGoogleIfSignedIn &&
        account != null &&
        account.hasDriveAccess) {
      try {
        final outcome = await ref
            .read(googleSheetsServiceProvider)
            .createGoogleSpreadsheet(
              googleEmail: account.email,
              accessToken: account.accessToken,
              title: title,
              sheetName: sheetName,
              headers: headers,
            );
        await createOrActivateSession(
          title: title,
          excelFilePath: outcome.config.localMirrorPath,
          sheetName: outcome.preview.activeSheet,
          targetColumn:
              outcome.preview.suggestedTargetColumnLetter ?? 'A',
          keyColumnLetter: outcome.preview.keyColumnLetter,
          valueType: ColumnValueType.text,
          mode: state.activeSession?.mode ?? ScanMode.table,
        );
        state = state.copyWith(
          excelPreview: outcome.preview,
          googleExcelConfig: outcome.config,
        );
        return outcome.preview;
      } catch (_) {
        // Offline or API error: seamlessly create local .xlsx instead.
      }
    }

    await disconnectGoogleSheet();
    final path = await ref.read(excelServiceProvider).createNewWorkbook(
          title: title,
          sheetName: sheetName,
          headers: headers,
          initialRows: initialRows,
          userFolderId: ref.read(authProvider).user?.id,
        );
    final preview = await loadWorkbookFromPath(path, preferredSheet: sheetName);
    await createOrActivateSession(
      title: title,
      excelFilePath: path,
      sheetName: preview.activeSheet,
      targetColumn: preview.suggestedTargetColumnLetter ?? 'A',
      keyColumnLetter: preview.keyColumnLetter,
      valueType: ColumnValueType.text,
      mode: state.activeSession?.mode ?? ScanMode.table,
    );
    return preview;
  }

  Future<ExcelWorkbookPreview> addSheetTabAndSelect({
    required String tabName,
    List<String> headers = const [],
  }) async {
    final path =
        state.excelPreview?.filePath ?? state.activeSession?.excelFilePath;
    if (path == null || path.isEmpty) {
      return createNewSheetWorkbook(
        title: 'Quick_Scan_Sheet',
        sheetName: tabName,
        headers: headers,
      );
    }
    await ref.read(excelServiceProvider).createNewSheetTab(
          filePath: path,
          newSheetName: tabName,
          headers: headers,
        );
    final preview = await loadWorkbookFromPath(path, preferredSheet: tabName);
    final active = state.activeSession;
    if (active != null) {
      await ref.read(storageRepositoryProvider).saveSession(
            active.copyWith(
              sheetName: preview.activeSheet,
              updatedAt: DateTime.now(),
            ),
          );
    }
    await loadAll(skipGoogleSilentAuth: true, refreshExcelPreview: false);
    return preview;
  }

  Future<ExcelWorkbookPreview> loadWorkbookFromPath(
    String filePath, {
    String? preferredSheet,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    await _ensureFormattingLoaded(excelSvc);
    final preview = await excelSvc.inspectWorkbook(
      filePath,
      preferredSheet: preferredSheet,
    );
    final policy = await _resolvePolicyFor(
      excelFilePath: filePath,
      sheetLabel: preview.fileName,
      googleCfg: state.googleExcelConfig,
    );
    state = state.copyWith(excelPreview: preview, activeSheetPolicy: policy);
    final active = state.activeSession;
    if (active != null && active.excelFilePath == filePath) {
      await ref.read(storageRepositoryProvider).saveSession(
            active.copyWith(
              sheetName: preview.activeSheet,
              updatedAt: DateTime.now(),
            ),
          );
    }
    return preview;
  }

  Future<ExcelWorkbookPreview> uploadWorkbookFromPickedFile({
    String? sourcePath,
    Uint8List? bytes,
    required String originalFileName,
    bool activateOnCurrentSession = false,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    await _ensureFormattingLoaded(excelSvc);
    final persistedPath = await excelSvc.persistUploadedWorkbook(
      sourcePath: sourcePath,
      bytes: bytes,
      originalFileName: originalFileName,
      userFolderId: ref.read(authProvider).user?.id,
    );
    await disconnectGoogleSheet();
    final preview = await loadWorkbookFromPath(persistedPath);
    if (activateOnCurrentSession) {
      final rawTitle = ExcelService.cleanDisplayTitle(originalFileName);
      final displayTitle =
          rawTitle.isNotEmpty ? rawTitle : ExcelService.cleanDisplayTitle(preview.fileName);
      await _savePreviewAsSession(
        preview: preview,
        displayTitle: displayTitle,
        activate: true,
        reloadAfter: true,
      );
    }
    return preview;
  }

  Future<ScanSession> _savePreviewAsSession({
    required ExcelWorkbookPreview preview,
    required String displayTitle,
    required bool activate,
    required bool reloadAfter,
  }) async {
    final current = state.activeSession;
    final storage = ref.read(storageRepositoryProvider);
    final user = ref.read(authProvider).user;
    final isUntouchedStarter = current != null &&
        current.title == 'Quick Scan Sheet' &&
        current.scannedCount == 0 &&
        current.excelFilePath.endsWith('Quick_Scan_Sheet.xlsx');

    final ScanSession savedSession;
    if (isUntouchedStarter) {
      savedSession = current.copyWith(
        title: displayTitle,
        excelFilePath: preview.filePath,
        sheetName: preview.activeSheet,
        targetColumn: preview.suggestedTargetColumnLetter ?? current.targetColumn,
        keyColumnLetter: preview.keyColumnLetter,
        updatedAt: DateTime.now(),
      );
      await storage.saveSession(savedSession);
      // Always mark the starter slot claimed so subsequent batch items
      // create distinct sessions instead of overwriting the first upload.
      state = state.copyWith(activeSession: savedSession);
      if (activate) {
        await selectSession(savedSession);
      }
      if (reloadAfter) {
        await loadAll(skipGoogleSilentAuth: true, refreshExcelPreview: false);
      }
    } else {
      final now = DateTime.now();
      savedSession = ScanSession(
        id: 'SES-${_uuid.v4().substring(0, 8).toUpperCase()}',
        title: displayTitle.trim().isEmpty ? 'Quick Scan Sheet' : displayTitle.trim(),
        excelFilePath: preview.filePath,
        sheetName: preview.activeSheet,
        targetColumn: preview.suggestedTargetColumnLetter ?? 'C',
        keyColumnLetter: preview.keyColumnLetter,
        valueType: ColumnValueType.text,
        mode: current?.mode ?? ScanMode.table,
        scannedCount: 0,
        ownerId: user?.id ?? 'USR-LOCAL-01',
        ownerName: user?.name ?? 'User',
        isSynced: false,
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveSession(savedSession);
      if (activate) {
        state = state.copyWith(activeSession: savedSession);
        await selectSession(savedSession);
      }
      if (reloadAfter) {
        await loadAll(skipGoogleSilentAuth: true, refreshExcelPreview: false);
      }
    }
    return savedSession;
  }

  /// Persists and registers a converted table (e.g. from PDF/DOCX/image/HTML)
  /// as a standalone `.xlsx` file + [ScanSession].
  Future<BatchWorkbookUploadItem> importConvertedTableAsSession({
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
    String sheetName = 'Sheet1',
    bool activate = true,
    bool reloadAfter = true,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    await _ensureFormattingLoaded(excelSvc);
    final persistedPath = await excelSvc.createNewWorkbook(
      title: title,
      sheetName: sheetName,
      headers: headers,
      initialRows: rows,
      userFolderId: ref.read(authProvider).user?.id,
    );
    final preview = await loadWorkbookFromPath(
      persistedPath,
      preferredSheet: sheetName,
    );
    final cleanTitle = ExcelService.cleanDisplayTitle(title);
    final session = await _savePreviewAsSession(
      preview: preview,
      displayTitle: cleanTitle.isEmpty ? 'Imported_Sheet' : cleanTitle,
      activate: activate,
      reloadAfter: reloadAfter,
    );
    return BatchWorkbookUploadItem(session: session, preview: preview);
  }

  /// Imports multiple selected spreadsheet files at once, saving a distinct
  /// [ScanSession] for every valid workbook so the user can switch or merge
  /// across all uploaded sheets immediately.
  Future<BatchWorkbookUploadResult> uploadMultipleWorkbooksFromFiles(
    List<BatchUploadItemInput> files, {
    bool activateLast = true,
    void Function(int index, int total, String fileName)? onProgress,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    await _ensureFormattingLoaded(excelSvc);
    final userFolderId = ref.read(authProvider).user?.id;
    final imported = <BatchWorkbookUploadItem>[];
    final failed = <String, String>{};

    if (files.isNotEmpty) {
      await disconnectGoogleSheet();
    }

    for (var i = 0; i < files.length; i++) {
      final item = files[i];
      onProgress?.call(i, files.length, item.originalFileName);
      try {
        final persistedPath = await excelSvc.persistUploadedWorkbook(
          sourcePath: item.sourcePath,
          bytes: item.bytes,
          originalFileName: item.originalFileName,
          userFolderId: userFolderId,
        );
        final preview = await excelSvc.inspectWorkbook(persistedPath);
        final rawTitle = ExcelService.cleanDisplayTitle(item.originalFileName);
        final displayTitle = rawTitle.isNotEmpty
            ? rawTitle
            : ExcelService.cleanDisplayTitle(preview.fileName);
        final session = await _savePreviewAsSession(
          preview: preview,
          displayTitle: displayTitle,
          activate: false,
          reloadAfter: false,
        );
        imported.add(BatchWorkbookUploadItem(session: session, preview: preview));
      } on FormatException catch (e) {
        failed[item.originalFileName] = e.message;
      } catch (e) {
        failed[item.originalFileName] = '$e';
      }
    }

    if (imported.isNotEmpty) {
      if (activateLast) {
        await selectSession(imported.last.session);
      }
      await loadAll(skipGoogleSilentAuth: true, refreshExcelPreview: false);
    }

    return BatchWorkbookUploadResult(imported: imported, failed: failed);
  }

  Future<GoogleSheetConnectOutcome> connectGoogleSheet({
    required String googleEmail,
    required String sheetUrlOrId,
    String? preferredSheetName,
    String? accessToken,
    String? appsScriptWebhookUrl,
  }) async {
    final outcome =
        await ref.read(googleSheetsServiceProvider).connectAndDownloadSheet(
              googleEmail: googleEmail,
              sheetUrlOrId: sheetUrlOrId,
              preferredSheetName: preferredSheetName,
              accessToken: accessToken,
              appsScriptWebhookUrl: appsScriptWebhookUrl,
            );
    final policy = await _resolvePolicyFor(
      excelFilePath: outcome.config.localMirrorPath,
      sheetLabel: outcome.preview.fileName,
      googleCfg: outcome.config,
    );
    final active = state.activeSession;
    if (active != null) {
      await ref.read(storageRepositoryProvider).saveSession(
            active.copyWith(
              excelFilePath: outcome.config.localMirrorPath,
              sheetName: outcome.preview.activeSheet,
              updatedAt: DateTime.now(),
            ),
          );
    }
    state = state.copyWith(
      excelPreview: outcome.preview,
      googleExcelConfig: outcome.config,
      activeSheetPolicy: policy,
    );
    await loadAll();
    return outcome;
  }

  Future<GoogleSheetConnectOutcome> createOfflineGoogleMirror({
    required String googleEmail,
    required String sheetUrlOrId,
    String? preferredSheetName,
    String? accessToken,
    String? appsScriptWebhookUrl,
  }) async {
    final outcome =
        await ref.read(googleSheetsServiceProvider).createLinkedOfflineMirror(
              googleEmail: googleEmail,
              sheetUrlOrId: sheetUrlOrId,
              preferredSheetName: preferredSheetName,
              accessToken: accessToken,
              appsScriptWebhookUrl: appsScriptWebhookUrl,
            );
    final policy = await _resolvePolicyFor(
      excelFilePath: outcome.config.localMirrorPath,
      sheetLabel: outcome.preview.fileName,
      googleCfg: outcome.config,
    );
    state = state.copyWith(
      excelPreview: outcome.preview,
      googleExcelConfig: outcome.config,
      activeSheetPolicy: policy,
    );
    return outcome;
  }

  void _assertCanEditActiveSheet() {
    final user = ref.read(authProvider).user;
    final gEmail = state.googleAccount?.email;
    final policy = state.activeSheetPolicy;
    if (policy != null && !policy.canEdit(user, activeGoogleEmail: gEmail)) {
      throw StateError(
        policy.editDeniedReason(user, activeGoogleEmail: gEmail),
      );
    }
  }

  Future<void> updateActiveSheetAccessMode({
    required SheetAccessMode mode,
    List<String>? allowedEditorEmails,
    bool syncRemotePermissions = true,
  }) async {
    final currentPolicy = state.activeSheetPolicy;
    if (currentPolicy == null) return;
    final user = ref.read(authProvider).user;
    final gEmail = state.googleAccount?.email;
    final updated = await ref.read(sheetAccessServiceProvider).updateAccessMode(
          current: currentPolicy,
          newMode: mode,
          actor: user,
          allowedEditorEmails: allowedEditorEmails,
          activeGoogleEmail: gEmail,
        );
    await ref.read(storageRepositoryProvider).addAuditEntry(
          AuditEntry(
            id: 'AUD-${_uuid.v4().substring(0, 8)}',
            sessionId: state.activeSession?.id ?? 'SHEET-ACCESS',
            recordKey: currentPolicy.sheetLabel,
            fieldName: 'Sheet Access',
            oldValue: currentPolicy.accessMode.label,
            newValue: updated.accessMode.label,
            changedByUserId: user?.id ?? 'USR-OWNER',
            changedByUserName: user?.name ?? 'Owner',
            reason: 'Updated workbook access level',
            timestamp: DateTime.now(),
          ),
        );
    state = state.copyWith(activeSheetPolicy: updated);

    if (syncRemotePermissions) {
      final activePath =
          state.excelPreview?.filePath ?? state.activeSession?.excelFilePath;
      final googleCfg = state.googleExcelConfig;
      if (googleCfg != null &&
          activePath != null &&
          googleCfg.localMirrorPath == activePath) {
        try {
          final authSvc = ref.read(googleAuthServiceProvider);
          final token =
              state.googleAccount?.accessToken ?? await authSvc.getValidAccessToken();
          if (token != null && token.isNotEmpty) {
            final res = await ref
                .read(googleSheetsServiceProvider)
                .updateDriveSharePermission(
                  fileId: googleCfg.spreadsheetId,
                  mode: updated.accessMode,
                  accessToken: token,
                  allowedEditorEmails: updated.allowedEditorEmails,
                  isDriveXlsxFile: googleCfg.isDriveXlsxFile,
                  onRefreshToken: (expired) => authSvc.getValidAccessToken(
                    forceRefreshAfter401: true,
                    expiredToken: expired,
                  ),
                );
            if (res.updatedRemote) {
              final nextCfg = googleCfg.copyWith(sheetUrl: res.shareUrl);
              await ref.read(googleSheetsServiceProvider).saveConfig(nextCfg);
              state = state.copyWith(googleExcelConfig: nextCfg);
            }
          }
        } catch (_) {}
      }
    }
    await loadAll();
  }

  /// Syncs Drive/Google Sheet sharing rules (`Edit Access`, `View Only`, or
  /// `Restricted`) and returns the ready-to-share URL + status message.
  /// When [forceNewLink] is true, uploads a fresh Google Sheet copy so a
  /// brand-new link is generated.
  Future<({String shareUrl, bool updatedRemote, String message})>
      shareGoogleSheetWithAccess({
    required SheetAccessMode mode,
    List<String> allowedEditorEmails = const [],
    bool convertIfLocal = false,
    bool forceNewLink = false,
    bool promptGoogleAuthIfNeeded = true,
  }) async {
    if (state.activeSheetPolicy != null &&
        state.canManagePolicyFor(ref.read(authProvider).user)) {
      await updateActiveSheetAccessMode(
        mode: mode,
        allowedEditorEmails: allowedEditorEmails,
        syncRemotePermissions: false,
      );
    }

    Future<void> ensureGoogleDriveAuth() async {
      if (!promptGoogleAuthIfNeeded) return;
      final authSvc = ref.read(googleAuthServiceProvider);
      var acc = state.googleAccount ?? await authSvc.tryAutoSilentSignIn();
      acc ??= await authSvc.signInInteractive();
      if (!acc.hasDriveAccess) {
        acc = await authSvc.authorizeDriveAndSheets();
      }
      state = state.copyWith(googleAccount: acc);
    }

    var googleCfg = state.googleExcelConfig;
    final activePath =
        state.excelPreview?.filePath ?? state.activeSession?.excelFilePath;
    final isLinked = googleCfg != null &&
        activePath != null &&
        googleCfg.localMirrorPath == activePath;

    if (!isLinked || forceNewLink) {
      if (!convertIfLocal && !forceNewLink) {
        throw const GoogleAuthException(
          'This workbook is local only. Enable "Create & Share Google Sheet Link" to generate a cloud link.',
        );
      }
      try {
        await syncActiveWorkbookToGoogleDrive(convertToGoogleSheet: true);
      } on GoogleAuthException catch (e) {
        if (!e.requiresScopeAuthorization || !promptGoogleAuthIfNeeded) {
          rethrow;
        }
        await ensureGoogleDriveAuth();
        await syncActiveWorkbookToGoogleDrive(convertToGoogleSheet: true);
      }
      googleCfg = state.googleExcelConfig;
    }

    if (googleCfg == null) {
      throw const GoogleAuthException('Google Sheet is not connected yet.');
    }

    final authSvc = ref.read(googleAuthServiceProvider);
    var token =
        state.googleAccount?.accessToken ?? await authSvc.getValidAccessToken();
    if ((token == null || token.isEmpty) && promptGoogleAuthIfNeeded) {
      try {
        await ensureGoogleDriveAuth();
        token = state.googleAccount?.accessToken ??
            await authSvc.getValidAccessToken();
      } catch (_) {}
    }

    late ({bool updatedRemote, String shareUrl, String message}) res;
    try {
      res = await ref
          .read(googleSheetsServiceProvider)
          .updateDriveSharePermission(
            fileId: googleCfg.spreadsheetId,
            mode: mode,
            accessToken: token,
            allowedEditorEmails: allowedEditorEmails,
            isDriveXlsxFile: googleCfg.isDriveXlsxFile,
            onRefreshToken: (expired) => authSvc.getValidAccessToken(
              forceRefreshAfter401: true,
              expiredToken: expired,
            ),
          );
    } on GoogleSheetConnectionException catch (e) {
      if (!e.requiresAuthOrSharing || !promptGoogleAuthIfNeeded) rethrow;
      await ensureGoogleDriveAuth();
      token = state.googleAccount?.accessToken ??
          await authSvc.getValidAccessToken();
      res = await ref
          .read(googleSheetsServiceProvider)
          .updateDriveSharePermission(
            fileId: googleCfg.spreadsheetId,
            mode: mode,
            accessToken: token,
            allowedEditorEmails: allowedEditorEmails,
            isDriveXlsxFile: googleCfg.isDriveXlsxFile,
            onRefreshToken: (expired) => authSvc.getValidAccessToken(
              forceRefreshAfter401: true,
              expiredToken: expired,
            ),
          );
    }
    final updatedCfg = googleCfg.copyWith(sheetUrl: res.shareUrl);
    await ref.read(googleSheetsServiceProvider).saveConfig(updatedCfg);
    state = state.copyWith(googleExcelConfig: updatedCfg);
    return (
      shareUrl: res.shareUrl,
      updatedRemote: res.updatedRemote,
      message: res.message,
    );
  }

  /// Generates a brand-new guaranteed-working self-contained Smart Excel Share
  /// link (`smartexcel://sheet?...`) encoding the workbook & permission policy
  /// so recipients can open it in-app even offline or without Google Drive.
  Future<String> createSmartSheetShareLink({
    required ExcelWorkbookPreview preview,
    required SheetAccessMode mode,
    List<String> allowedEditorEmails = const [],
  }) async {
    if (state.activeSheetPolicy != null &&
        state.canManagePolicyFor(ref.read(authProvider).user)) {
      await updateActiveSheetAccessMode(
        mode: mode,
        allowedEditorEmails: allowedEditorEmails,
        syncRemotePermissions: false,
      );
    }
    final latestPreview = state.excelPreview?.filePath == preview.filePath
        ? (state.excelPreview ?? preview)
        : preview;
    final user = ref.read(authProvider).user;
    final policy = state.activeSheetPolicy;
    final linkId = 'LNK-${_uuid.v4().substring(0, 8).toUpperCase()}';
    final payload = SheetShareLinkPayload.fromPreview(
      preview: latestPreview,
      linkId: linkId,
      accessMode: mode,
      ownerName: policy?.ownerName ?? user?.name ?? 'Sheet Owner',
      ownerEmail: policy?.ownerEmail ??
          state.googleAccount?.email ??
          user?.email ??
          'owner@gmail.com',
      allowedEditorEmails: allowedEditorEmails,
      formatting: ref.read(appSettingsProvider).excelFormatting,
    );
    return payload.toShareableLink();
  }

  /// Opens a shared `smartexcel://sheet?...`, `smartexcel://pack?...`, or
  /// Google Sheets URL into an active workbook, enforcing any shared policy.
  Future<ExcelWorkbookPreview> openSharedLink(String rawLink) async {
    final trimmed = rawLink.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Paste or open a valid sheet link.');
    }

    final sheetPayload = SheetShareLinkPayload.tryParseShareableLink(trimmed);
    if (sheetPayload != null) {
      final user = ref.read(authProvider).user;
      final excelSvc = ref.read(excelServiceProvider);
      final storage = ref.read(storageRepositoryProvider);
      final sheetName = sheetPayload.sheetName.trim().isEmpty
          ? 'Sheet1'
          : sheetPayload.sheetName.trim();
      final headers = sheetPayload.headers.isNotEmpty
          ? sheetPayload.headers
          : const ['Column A', 'Column B'];
      final path = await excelSvc.createNewWorkbook(
        title: sheetPayload.title,
        sheetName: sheetName,
        headers: headers,
        initialRows: sheetPayload.rows,
        userFolderId: user?.id,
      );

      // Replay per-cell custom styles if included in the shared link.
      for (final entry in sheetPayload.cellStyles.entries) {
        final parts = entry.key.split(':');
        if (parts.length != 2) continue;
        final r = int.tryParse(parts[0]);
        final c = int.tryParse(parts[1]);
        if (r == null || c == null) continue;
        final s = entry.value;
        await excelSvc.updateCellsStyle(
          filePath: path,
          sheetName: sheetName,
          cells: [(rowIndex: r, colIndex: c)],
          fontFamily: s.fontFamily,
          fontSize: s.fontSize,
          bold: s.bold,
          italic: s.italic,
          underline: s.underline,
          fontColorHex: s.fontColorHex,
          bgColorHex: s.bgColorHex,
        );
      }

      if (sheetPayload.formatting != null) {
        excelSvc.defaultFormatting = sheetPayload.formatting!;
      }

      final now = DateTime.now();
      final session = ScanSession(
        id: 'SES-${_uuid.v4().substring(0, 8).toUpperCase()}',
        title: sheetPayload.title,
        excelFilePath: path,
        sheetName: sheetName,
        targetColumn: headers.length > 2 ? 'C' : (headers.length > 1 ? 'B' : 'A'),
        keyColumnLetter: 'A',
        valueType: ColumnValueType.text,
        mode: ScanMode.singleValue,
        scannedCount: sheetPayload.rows.length,
        ownerId: 'OWN-${sheetPayload.ownerEmail.toLowerCase()}',
        ownerName: sheetPayload.ownerName,
        category: 'Shared',
        createdAt: now,
        updatedAt: now,
      );
      await storage.saveSession(session);

      final policyKey = SheetAccessService.policyKeyFor(excelFilePath: path);
      final policy = SheetAccessPolicy(
        sheetKey: policyKey,
        sheetLabel: ExcelService.cleanDisplayTitle(sheetPayload.title),
        accessMode: sheetPayload.accessMode,
        ownerId: 'OWN-${sheetPayload.ownerEmail.toLowerCase()}',
        ownerName: sheetPayload.ownerName,
        ownerEmail: sheetPayload.ownerEmail,
        ownerRole: Role.owner,
        allowedEditorEmails: sheetPayload.allowedEditorEmails,
        updatedAt: now,
      );
      await ref.read(sheetAccessServiceProvider).savePolicy(policy);

      await selectSession(session);
      final preview = await excelSvc.inspectWorkbook(
        path,
        preferredSheet: sheetName,
      );
      state = state.copyWith(
        excelPreview: preview,
        activeSheetPolicy: policy,
      );
      await loadAll(skipGoogleSilentAuth: true);
      return preview;
    }

    final pack = DocumentPack.tryParseShareableLink(trimmed);
    if (pack != null) {
      return createWorkbookFromDocumentPack(pack);
    }

    final gSheetId = GoogleSheetsService.extractSpreadsheetId(trimmed);
    if (gSheetId != null) {
      final email = state.googleAccount?.email ??
          ref.read(authProvider).user?.email ??
          'guest@gmail.com';
      final token = state.googleAccount?.accessToken ??
          await ref.read(googleAuthServiceProvider).getValidAccessToken();
      final outcome = await connectGoogleSheet(
        googleEmail: email,
        sheetUrlOrId: trimmed,
        accessToken: token,
      );
      return outcome.preview;
    }

    throw const FormatException(
      'Unsupported link. Paste a Smart Excel link (smartexcel://sheet?...) or Google Sheets URL.',
    );
  }

  Future<void> transferActiveSheetOwnership({
    required String newOwnerName,
    required String newOwnerEmail,
    Role newOwnerRole = Role.owner,
  }) async {
    final currentPolicy = state.activeSheetPolicy;
    if (currentPolicy == null) return;
    final user = ref.read(authProvider).user;
    final gEmail = state.googleAccount?.email;
    final updated =
        await ref.read(sheetAccessServiceProvider).transferOwnership(
              current: currentPolicy,
              actor: user,
              newOwnerName: newOwnerName,
              newOwnerEmail: newOwnerEmail,
              newOwnerRole: newOwnerRole,
              activeGoogleEmail: gEmail,
            );
    await ref.read(storageRepositoryProvider).addAuditEntry(
          AuditEntry(
            id: 'AUD-${_uuid.v4().substring(0, 8)}',
            sessionId: state.activeSession?.id ?? 'SHEET-OWNER',
            recordKey: currentPolicy.sheetLabel,
            fieldName: 'Sheet Ownership',
            oldValue: '${currentPolicy.ownerName} (${currentPolicy.ownerEmail})',
            newValue: '${updated.ownerName} (${updated.ownerEmail})',
            changedByUserId: user?.id ?? 'USR-OWNER',
            changedByUserName: user?.name ?? 'Owner',
            reason: 'Transferred workbook ownership',
            timestamp: DateTime.now(),
          ),
        );
    state = state.copyWith(activeSheetPolicy: updated);
    await loadAll();
  }

  Future<void> disconnectGoogleSheet() async {
    await ref.read(googleSheetsServiceProvider).disconnect();
    state = state.copyWith(clearGoogleExcelConfig: true);
  }

  Future<void> saveAreaTemplate({
    required String name,
    required String targetColumn,
    required ColumnValueType valueType,
  }) async {
    await saveCustomAreaTemplate(
      name: name,
      targetColumn: targetColumn,
      valueType: valueType,
      area: state.selectedArea,
      applyImmediately: false,
    );
  }

  Future<void> saveCustomAreaTemplate({
    required String name,
    required String targetColumn,
    required ColumnValueType valueType,
    required NormalizedRect area,
    bool applyImmediately = true,
  }) async {
    final tpl = AreaTemplate(
      id: 'TPL-${_uuid.v4().substring(0, 6).toUpperCase()}',
      name: name,
      targetColumn: targetColumn,
      valueType: valueType,
      area: area,
      createdAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveAreaTemplate(tpl);
    if (applyImmediately) {
      state = state.copyWith(selectedArea: area);
    }
    await loadAll();
  }

  /// Converts a scanned entry (single value OR multi-column values) directly
  /// into the chosen Excel / Google Sheet, saves proof, and logs edit history.
  Future<ScanResult> convertScanToSheet({
    required String rowKey,
    String rowLabel = '',
    required String rawOcrText,
    required String confirmedValue,
    required List<DigitConfidence> digitConfidences,
    required double overallConfidence,
    required Uint8List? croppedProofBytes,
    String? barcodeValue,
    String? overrideSheetName,
    String? overrideTargetColumn,
    String? overrideKeyColumn,
    ColumnValueType? overrideValueType,
    Map<String, String> multiColumnValues = const {},
    Map<String, String> multiColumnHeaders = const {},
    Map<String, ColumnValueType> multiColumnTypes = const {},
    bool matchByKey = false,
  }) async {
    final storage = ref.read(storageRepositoryProvider);
    final excelSvc = ref.read(excelServiceProvider);
    await _ensureFormattingLoaded(excelSvc);
    final imgSvc = ref.read(imageProcessingServiceProvider);
    final syncRepo = ref.read(syncBackupRepositoryProvider);
    final session = state.activeSession;
    if (session == null) {
      throw StateError('No active sheet. Select or create an Excel sheet first.');
    }
    _assertCanEditActiveSheet();
    final user = ref.read(authProvider).user;

    final targetSheet = overrideSheetName?.trim().isNotEmpty == true
        ? overrideSheetName!.trim()
        : session.sheetName;
    final targetCol = overrideTargetColumn?.trim().isNotEmpty == true
        ? overrideTargetColumn!.trim().toUpperCase()
        : session.targetColumn;
    final valType = overrideValueType ?? session.valueType;

    var proofPath = '';
    if (croppedProofBytes != null && croppedProofBytes.isNotEmpty) {
      try {
        final settings = ref.read(appSettingsProvider);
        proofPath = await imgSvc.saveProofImage(
          croppedBytes: croppedProofBytes,
          sessionId: session.id,
          recordKey: rowKey.isNotEmpty ? rowKey : 'SCAN',
          encryptProof: settings.encryptProofImages,
        );
      } catch (_) {
        proofPath = '';
      }
    }

    int? writtenRow;
    final keyCol = (overrideKeyColumn?.trim().isNotEmpty == true)
        ? overrideKeyColumn!.trim().toUpperCase()
        : ((state.excelPreview?.filePath == session.excelFilePath)
            ? (state.excelPreview?.keyColumnLetter ?? session.keyColumnLetter)
            : session.keyColumnLetter);
    final labelCol = (state.excelPreview?.filePath == session.excelFilePath)
        ? state.excelPreview?.labelColumnLetter
        : 'B';

    try {
      if (multiColumnValues.isNotEmpty) {
        writtenRow = await excelSvc.appendColumnValuesRow(
          filePath: session.excelFilePath,
          sheetName: targetSheet,
          columnValues: multiColumnValues,
          columnTypes: {
            targetCol: valType,
            ...multiColumnTypes,
          },
          columnHeaders: multiColumnHeaders,
          rowKey: rowKey,
          keyColumnLetter: keyCol,
          matchByKey: matchByKey && rowKey.trim().isNotEmpty,
        );
      } else {
        writtenRow = await excelSvc.writeCellByKeyOrAppend(
          filePath: session.excelFilePath,
          sheetName: targetSheet,
          rowKey: rowKey,
          rowLabel: rowLabel,
          targetColumnLetter: targetCol,
          value: confirmedValue,
          valueType: valType,
          keyColumnLetter: keyCol,
          labelColumnLetter: labelCol,
          matchByKey: matchByKey && rowKey.trim().isNotEmpty,
        );
      }
    } catch (_) {
      if (await File(session.excelFilePath).exists()) {
        rethrow;
      }
    }

    await _pushLiveToGoogleIfConnected(
      filePath: session.excelFilePath,
      sheetName: targetSheet,
      rowKey: rowKey,
      rowLabel: rowLabel,
      targetColumn: targetCol,
      confirmedValue: confirmedValue,
      writtenRow: writtenRow,
      keyCol: keyCol,
      multiColumnValues: multiColumnValues,
    );

    final result = ScanResult(
      id: 'RES-${_uuid.v4().substring(0, 8).toUpperCase()}',
      sessionId: session.id,
      rowKey: rowKey.trim().isEmpty ? 'ROW-${(writtenRow ?? 0) + 1}' : rowKey.trim(),
      rowLabel: rowLabel.trim(),
      barcodeValue: barcodeValue,
      rawOcrText: rawOcrText,
      confirmedValue: confirmedValue,
      valueType: valType,
      digitConfidences: digitConfidences,
      overallConfidence: overallConfidence,
      croppedImagePath: proofPath,
      excelRowIndex: writtenRow,
      targetColumn: targetCol,
      extraColumnValues: multiColumnValues,
      isEncryptedProof: ref.read(appSettingsProvider).encryptProofImages,
      scannedAt: DateTime.now(),
    );

    await storage.saveScanResult(result);

    final compactRaw = rawOcrText.replaceAll(RegExp(r'\s+'), ' ').trim();
    final compactConfirmed =
        confirmedValue.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (multiColumnValues.isEmpty &&
        compactRaw.isNotEmpty &&
        compactRaw != compactConfirmed) {
      await storage.recordOcrCorrection(
        userId: user?.id ?? session.ownerId,
        rawOcr: compactRaw,
        correctedValue: compactConfirmed,
      );
      await storage.addAuditEntry(
        AuditEntry(
          id: 'AUD-${_uuid.v4().substring(0, 8)}',
          sessionId: session.id,
          recordKey: result.rowKey,
          fieldName: 'Col $targetCol',
          oldValue: compactRaw.length > 90
              ? '${compactRaw.substring(0, 90)}...'
              : compactRaw,
          newValue: compactConfirmed.length > 90
              ? '${compactConfirmed.substring(0, 90)}...'
              : compactConfirmed,
          changedByUserId: user?.id ?? session.ownerId,
          changedByUserName: user?.name ?? session.ownerName,
          reason: 'Edited before converting to sheet',
          timestamp: DateTime.now(),
        ),
      );
    }

    final updatedResults = await storage.getResultsForSession(session.id);
    await storage.saveSession(
      session.copyWith(
        sheetName: targetSheet,
        targetColumn: targetCol,
        scannedCount: updatedResults.length,
        isSynced: false,
        updatedAt: DateTime.now(),
      ),
    );
    await syncRepo.queueForSync(payloadType: 'result', referenceId: result.id);
    await loadAll(skipGoogleSilentAuth: true);
    return result;
  }

  Future<void> _pushLiveToGoogleIfConnected({
    required String filePath,
    required String sheetName,
    required String rowKey,
    required String rowLabel,
    required String targetColumn,
    required String confirmedValue,
    required int? writtenRow,
    required String keyCol,
    Map<String, String> multiColumnValues = const {},
  }) async {
    final googleCfg = state.googleExcelConfig;
    if (googleCfg == null || filePath != googleCfg.localMirrorPath) return;

    final authSvc = ref.read(googleAuthServiceProvider);
    final cachedAccToken = state.googleAccount?.accessToken;
    var freshToken = (cachedAccToken != null && cachedAccToken.isNotEmpty)
        ? cachedAccToken
        : await authSvc.getValidAccessToken();
    final driveOverride =
        (authSvc.currentSession?.hasDriveAccess == true) ? null : freshToken;

    if (!googleCfg.isDriveXlsxFile &&
        (googleCfg.supportsLiveWriteBack ||
            (freshToken != null && freshToken.isNotEmpty))) {
      try {
        final cfgForTab = googleCfg.copyWith(sheetName: sheetName);
        if (multiColumnValues.isNotEmpty) {
          final isMatchedExisting =
              writtenRow != null && rowKey.trim().isNotEmpty;
          if (isMatchedExisting) {
            for (final entry in multiColumnValues.entries) {
              await ref.read(googleSheetsServiceProvider).pushCellUpdateToGoogleSheet(
                    config: cfgForTab,
                    rowKey: rowKey,
                    rowLabel: rowLabel,
                    targetColumnLetter: entry.key,
                    value: entry.value,
                    excelRowIndex: writtenRow,
                    keyColumnLetter: keyCol,
                    overrideAccessToken: freshToken,
                    onRefreshToken: (expired) async {
                      final refreshed = await authSvc.getValidAccessToken(
                        forceRefreshAfter401: true,
                        expiredToken: expired,
                      );
                      if (refreshed != null && refreshed.isNotEmpty) {
                        freshToken = refreshed;
                        final curAcc = state.googleAccount;
                        if (curAcc != null) {
                          final updatedAcc =
                              curAcc.copyWith(accessToken: refreshed);
                          final updatedCfg =
                              googleCfg.copyWith(accessToken: refreshed);
                          await ref
                              .read(googleSheetsServiceProvider)
                              .saveConfig(updatedCfg);
                          state = state.copyWith(
                            googleAccount: updatedAcc,
                            googleExcelConfig: updatedCfg,
                          );
                        }
                      }
                      return refreshed;
                    },
                  );
            }
          } else {
            final maxCol = multiColumnValues.keys
                .map(ExcelService.columnLetterToIndex)
                .fold<int>(0, (a, b) => a > b ? a : b);
            final rowList = List<String>.filled(maxCol + 1, '');
            for (final entry in multiColumnValues.entries) {
              rowList[ExcelService.columnLetterToIndex(entry.key)] = entry.value;
            }
            await ref.read(googleSheetsServiceProvider).appendRowsToGoogleSheet(
                  config: cfgForTab,
                  rows: [rowList],
                  overrideAccessToken: freshToken,
                  onRefreshToken: (expired) async {
                    final refreshed = await authSvc.getValidAccessToken(
                      forceRefreshAfter401: true,
                      expiredToken: expired,
                    );
                    if (refreshed != null && refreshed.isNotEmpty) {
                      freshToken = refreshed;
                      final curAcc = state.googleAccount;
                      if (curAcc != null) {
                        final updatedAcc = curAcc.copyWith(accessToken: refreshed);
                        final updatedCfg =
                            googleCfg.copyWith(accessToken: refreshed);
                        await ref
                            .read(googleSheetsServiceProvider)
                            .saveConfig(updatedCfg);
                        state = state.copyWith(
                          googleAccount: updatedAcc,
                          googleExcelConfig: updatedCfg,
                        );
                      }
                    }
                    return refreshed;
                  },
                );
          }
        } else {
          await ref.read(googleSheetsServiceProvider).pushCellUpdateToGoogleSheet(
                config: cfgForTab,
                rowKey: rowKey,
                rowLabel: rowLabel,
                targetColumnLetter: targetColumn,
                value: confirmedValue,
                excelRowIndex: writtenRow,
                keyColumnLetter: keyCol,
                overrideAccessToken: freshToken,
                onRefreshToken: (expired) async {
                  final refreshed = await authSvc.getValidAccessToken(
                    forceRefreshAfter401: true,
                    expiredToken: expired,
                  );
                  if (refreshed != null && refreshed.isNotEmpty) {
                    freshToken = refreshed;
                    final curAcc = state.googleAccount;
                    if (curAcc != null) {
                      final updatedAcc = curAcc.copyWith(accessToken: refreshed);
                      final updatedCfg = googleCfg.copyWith(accessToken: refreshed);
                      await ref
                          .read(googleSheetsServiceProvider)
                          .saveConfig(updatedCfg);
                      state = state.copyWith(
                        googleAccount: updatedAcc,
                        googleExcelConfig: updatedCfg,
                      );
                    }
                  }
                  return refreshed;
                },
              );
        }
      } catch (_) {}
    } else if (googleCfg.isDriveXlsxFile &&
        ref.read(appSettingsProvider).autoSyncOnWifi &&
        freshToken != null &&
        freshToken.isNotEmpty) {
      try {
        final file = File(filePath);
        if (await file.exists()) {
          await authSvc.uploadWorkbookToDrive(
            fileName: state.excelPreview?.fileName ?? 'Smart_Scan_Sheet.xlsx',
            xlsxBytes: await file.readAsBytes(),
            existingDriveFileId: googleCfg.spreadsheetId,
            overrideToken: driveOverride,
          );
        }
      } catch (_) {}
    }
  }

  Future<void> deleteResultAndUndo(ScanResult result) async {
    _assertCanEditActiveSheet();
    final storage = ref.read(storageRepositoryProvider);
    final excelSvc = ref.read(excelServiceProvider);
    final session = state.sessions.cast<ScanSession?>().firstWhere(
          (s) => s?.id == result.sessionId,
          orElse: () => state.activeSession,
        );

    await storage.deleteScanResult(result.id);
    if (result.croppedImagePath.trim().isNotEmpty) {
      try {
        final proofFile = File(result.croppedImagePath);
        if (await proofFile.exists()) {
          await proofFile.delete();
        }
      } catch (_) {}
    }

    // Clear the exact Excel cell written by this result (instead of blindly popping undo stack).
    if (session != null && result.excelRowIndex != null) {
      try {
        if (await File(session.excelFilePath).exists()) {
          await excelSvc.clearCellAt(
            filePath: session.excelFilePath,
            sheetName: session.sheetName,
            rowIndex: result.excelRowIndex!,
            colIndex: ExcelService.columnLetterToIndex(result.targetColumn),
          );
        }
      } catch (_) {}
    }

    if (session != null) {
      final remaining = await storage.getResultsForSession(session.id);
      await storage.saveSession(
        session.copyWith(
          scannedCount: remaining.length,
          updatedAt: DateTime.now(),
        ),
      );
    }
    await loadAll(skipGoogleSilentAuth: true);
  }

  Future<void> updateScanResultEntry(
    ScanResult result, {
    required String newValue,
    String? newRowKey,
    String? newRowLabel,
  }) async {
    _assertCanEditActiveSheet();
    final storage = ref.read(storageRepositoryProvider);
    final excelSvc = ref.read(excelServiceProvider);
    final user = ref.read(authProvider).user;
    final cleanVal = newValue.trim();
    final cleanKey = newRowKey?.trim();
    final cleanLabel = newRowLabel?.trim();

    final updated = result.copyWith(
      confirmedValue: cleanVal,
      rowKey: (cleanKey != null && cleanKey.isNotEmpty) ? cleanKey : result.rowKey,
      rowLabel: cleanLabel ?? result.rowLabel,
    );
    await storage.saveScanResult(updated);

    final session = state.sessions.cast<ScanSession?>().firstWhere(
          (s) => s?.id == result.sessionId,
          orElse: () => state.activeSession,
        );
    if (session != null &&
        result.excelRowIndex != null &&
        await File(session.excelFilePath).exists()) {
      await excelSvc.updateCellDirect(
        filePath: session.excelFilePath,
        sheetName: session.sheetName,
        rowIndex: result.excelRowIndex!,
        colIndex: ExcelService.columnLetterToIndex(result.targetColumn),
        value: cleanVal,
        valueType: result.valueType,
      );
      if (cleanKey != null && cleanKey.isNotEmpty && cleanKey != result.rowKey) {
        await excelSvc.updateCellDirect(
          filePath: session.excelFilePath,
          sheetName: session.sheetName,
          rowIndex: result.excelRowIndex!,
          colIndex: ExcelService.columnLetterToIndex(session.keyColumnLetter),
          value: cleanKey,
        );
      }
    }

    await storage.addAuditEntry(
      AuditEntry(
        id: 'AUD-${_uuid.v4().substring(0, 8)}',
        sessionId: result.sessionId,
        recordKey: updated.rowKey,
        fieldName: 'Col ${result.targetColumn}',
        oldValue: result.confirmedValue,
        newValue: cleanVal,
        changedByUserId: user?.id ?? session?.ownerId ?? 'USR-LOCAL-01',
        changedByUserName: user?.name ?? session?.ownerName ?? 'User',
        reason: 'Edited scanned entry from history',
        timestamp: DateTime.now(),
      ),
    );
    await loadAll(skipGoogleSilentAuth: true);
  }

  Future<ExcelWorkbookPreview?> renameActiveWorkbookTitle(
    String newTitle, {
    ScanSession? targetSession,
  }) async {
    final clean = newTitle
        .replaceAll(RegExp(r'\.xlsx$', caseSensitive: false), '')
        .trim();
    if (clean.isEmpty) return state.excelPreview;

    final excelSvc = ref.read(excelServiceProvider);
    final storage = ref.read(storageRepositoryProvider);
    final session = targetSession ?? state.activeSession;
    final currentPath = session?.excelFilePath ?? state.excelPreview?.filePath;
    if (currentPath == null || currentPath.isEmpty) return state.excelPreview;

    final renamedPath = await excelSvc.renameWorkbookFile(
      sourcePath: currentPath,
      newTitle: clean,
    );

    if (session != null) {
      await storage.saveSession(
        session.copyWith(
          title: clean,
          excelFilePath: renamedPath,
          updatedAt: DateTime.now(),
        ),
      );
    }
    // Keep any other sessions referencing the same file path in sync
    for (final s in state.sessions) {
      if (s.id != session?.id && s.excelFilePath == currentPath) {
        await storage.saveSession(
          s.copyWith(
            title: clean,
            excelFilePath: renamedPath,
            updatedAt: DateTime.now(),
          ),
        );
      }
    }

    final googleCfg = state.googleExcelConfig;
    if (googleCfg != null && googleCfg.localMirrorPath == currentPath) {
      final updatedCfg = googleCfg.copyWith(localMirrorPath: renamedPath);
      await ref.read(googleSheetsServiceProvider).saveConfig(updatedCfg);
    }

    final isTargetActive = targetSession == null ||
        state.activeSession?.id == session?.id ||
        state.excelPreview?.filePath == currentPath;
    ExcelWorkbookPreview? refreshed;
    if (isTargetActive && await File(renamedPath).exists()) {
      refreshed = await excelSvc.inspectWorkbook(
        renamedPath,
        preferredSheet: state.excelPreview?.activeSheet ?? session?.sheetName,
      );
      state = state.copyWith(excelPreview: refreshed);
    }
    await loadAll(skipGoogleSilentAuth: true);
    return refreshed ?? state.excelPreview;
  }

  Future<void> renameSession(ScanSession session, String newTitle) async {
    await renameActiveWorkbookTitle(newTitle, targetSession: session);
  }

  Future<void> togglePinSession(ScanSession session) async {
    final updated = session.copyWith(
      isPinned: !session.isPinned,
      updatedAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveSession(updated);
    await loadAll(skipGoogleSilentAuth: true);
  }

  Future<void> updateSessionCategory(
    ScanSession session,
    String category,
  ) async {
    final updated = session.copyWith(
      category: category.trim(),
      updatedAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveSession(updated);
    await loadAll(skipGoogleSilentAuth: true);
  }

  Future<ScanSession> duplicateSession(ScanSession session) async {
    final user = ref.read(authProvider).user;
    final excelSvc = ref.read(excelServiceProvider);
    final storage = ref.read(storageRepositoryProvider);
    final newTitle = '${session.title} Copy';
    String newPath = session.excelFilePath;
    if (await File(session.excelFilePath).exists()) {
      newPath = await excelSvc.duplicateWorkbook(
        sourcePath: session.excelFilePath,
        newTitle: newTitle,
        userFolderId: user?.id,
      );
    } else {
      newPath = await excelSvc.createNewWorkbook(
        title: newTitle,
        sheetName: session.sheetName,
        userFolderId: user?.id,
      );
    }
    final now = DateTime.now();
    final duplicated = ScanSession(
      id: 'SES-${_uuid.v4().substring(0, 8).toUpperCase()}',
      title: newTitle,
      excelFilePath: newPath,
      sheetName: session.sheetName,
      targetColumn: session.targetColumn,
      keyColumnLetter: session.keyColumnLetter,
      valueType: session.valueType,
      mode: session.mode,
      scannedCount: 0,
      ownerId: user?.id ?? session.ownerId,
      ownerName: user?.name ?? session.ownerName,
      category: session.category,
      createdAt: now,
      updatedAt: now,
    );
    await storage.saveSession(duplicated);
    await loadAll(skipGoogleSilentAuth: true);
    await selectSession(duplicated);
    return duplicated;
  }

  Future<void> moveSessionToTrash(String sessionId) async {
    await ref.read(storageRepositoryProvider).softDeleteSession(sessionId);
    if (state.activeSession?.id == sessionId) {
      state = state.copyWith(clearActiveSession: true, clearExcelPreview: true);
    }
    await loadAll(skipGoogleSilentAuth: true);
  }

  Future<void> restoreSessionFromTrash(String sessionId) async {
    await ref.read(storageRepositoryProvider).restoreSession(sessionId);
    await loadAll(skipGoogleSilentAuth: true);
  }

  Future<void> permanentlyDeleteSession(ScanSession session) async {
    final storage = ref.read(storageRepositoryProvider);
    final excelSvc = ref.read(excelServiceProvider);
    await _cleanupSessionFilesOnDisk(session, excelSvc, storage);
    await storage.deleteSession(session.id);
    if (state.activeSession?.id == session.id) {
      state = state.copyWith(clearActiveSession: true, clearExcelPreview: true);
    }
    await loadAll(skipGoogleSilentAuth: true);
  }

  Future<void> deleteAreaTemplate(String id) async {
    await ref.read(storageRepositoryProvider).deleteAreaTemplate(id);
    await loadAll();
  }

  Future<void> deleteTableTemplate(String id) async {
    await ref.read(storageRepositoryProvider).deleteTableTemplate(id);
    await loadAll();
  }

  Future<void> deleteSession(String sessionId) async {
    await moveSessionToTrash(sessionId);
  }

  void updateTableGrid(DetectedTableGrid grid) {
    state = state.copyWith(activeTableGrid: grid);
  }

  Future<int> saveTableGridToExcel({
    required DetectedTableGrid grid,
    required Map<int, ColumnRule> columnMapping,
    int? keyColIndex,
    bool matchExistingByKey = false,
    String? overrideSheetName,
  }) async {
    final session = state.activeSession;
    if (session == null) return 0;
    _assertCanEditActiveSheet();

    final excelSvc = ref.read(excelServiceProvider);
    await _ensureFormattingLoaded(excelSvc);
    final storage = ref.read(storageRepositoryProvider);
    final targetSheet = overrideSheetName?.trim().isNotEmpty == true
        ? overrideSheetName!.trim()
        : session.sheetName;

    var written = 0;
    final matchedKeyCol = (state.excelPreview?.filePath == session.excelFilePath)
        ? state.excelPreview?.keyColumnLetter
        : null;
    try {
      written = await excelSvc.writeTableRows(
        filePath: session.excelFilePath,
        sheetName: targetSheet,
        tableRows: grid.cells,
        columnMapping: columnMapping,
        keySourceColumnIndex: keyColIndex,
        keyExcelColumnLetter: matchedKeyCol,
        matchExistingByKey: matchExistingByKey,
      );
    } catch (_) {
      if (await File(session.excelFilePath).exists()) {
        rethrow;
      }
      written = grid.cells
          .where((r) => r.any((c) => c.trim().isNotEmpty))
          .length;
    }

    // Save summary entries into SQLite for search & history
    final firstCol = columnMapping.isNotEmpty
        ? columnMapping.entries.first
        : null;
    final lastCol = columnMapping.isNotEmpty
        ? columnMapping.entries.last
        : null;

    final batchResults = <ScanResult>[];
    for (var i = 0; i < grid.cells.length; i++) {
      final row = grid.cells[i];
      if (row.isEmpty || row.every((c) => c.trim().isEmpty)) continue;
      final keyVal = (keyColIndex != null &&
              keyColIndex < row.length &&
              row[keyColIndex].trim().isNotEmpty)
          ? row[keyColIndex].trim()
          : (firstCol != null && firstCol.key < row.length
              ? row[firstCol.key].trim()
              : 'ROW-${i + 1}');
      final mainVal = (lastCol != null && lastCol.key < row.length)
          ? row[lastCol.key].trim()
          : row.where((c) => c.trim().isNotEmpty).join(' | ');
      final labelVal = row.length > 1 ? row[1].trim() : '';
      final conf = (i < grid.cellConfidences.length &&
              grid.cellConfidences[i].isNotEmpty)
          ? grid.cellConfidences[i].reduce((a, b) => a + b) /
              grid.cellConfidences[i].length
          : 0.9;

      batchResults.add(
        ScanResult(
          id: 'TBL-${_uuid.v4().substring(0, 8)}',
          sessionId: session.id,
          rowKey: keyVal.isEmpty ? 'ROW-${i + 1}' : keyVal,
          rowLabel: labelVal,
          rawOcrText: row.join(' | '),
          confirmedValue: mainVal,
          valueType: lastCol?.value.valueType ?? ColumnValueType.text,
          digitConfidences: mainVal
              .split('')
              .map((c) => DigitConfidence(character: c, confidence: conf))
              .toList(),
          overallConfidence: double.parse(conf.toStringAsFixed(2)),
          croppedImagePath: '',
          excelRowIndex: i + 1,
          targetColumn: lastCol?.value.excelColumnLetter ?? session.targetColumn,
          scannedAt: DateTime.now(),
        ),
      );
    }
    await storage.saveScanResultsBatch(batchResults);

    final updatedResults = await storage.getResultsForSession(session.id);
    await storage.saveSession(
      session.copyWith(
        sheetName: targetSheet,
        scannedCount: updatedResults.length,
        isSynced: false,
        updatedAt: DateTime.now(),
      ),
    );

    // Live push to Google Sheets or Drive .xlsx
    final googleCfg = state.googleExcelConfig;
    if (googleCfg != null && session.excelFilePath == googleCfg.localMirrorPath) {
      try {
        final authSvc = ref.read(googleAuthServiceProvider);
        final token = state.googleAccount?.accessToken ??
            await authSvc.getValidAccessToken();
        final driveOverride =
            (authSvc.currentSession?.hasDriveAccess == true) ? null : token;
        if (!googleCfg.isDriveXlsxFile &&
            token != null &&
            token.isNotEmpty) {
          final maxCol = columnMapping.values
              .map((r) => ExcelService.columnLetterToIndex(r.excelColumnLetter))
              .fold<int>(0, (a, b) => a > b ? a : b);
          final mappedRows = <List<String>>[];
          for (final row in grid.cells) {
            if (row.every((c) => c.trim().isEmpty)) continue;
            final out = List<String>.filled(maxCol + 1, '');
            for (final e in columnMapping.entries) {
              if (e.key < row.length) {
                out[ExcelService.columnLetterToIndex(e.value.excelColumnLetter)] =
                    row[e.key].trim();
              }
            }
            mappedRows.add(out);
          }
          await ref.read(googleSheetsServiceProvider).appendRowsToGoogleSheet(
                config: googleCfg.copyWith(sheetName: targetSheet),
                rows: mappedRows,
                overrideAccessToken: token,
                onRefreshToken: (expired) => authSvc.getValidAccessToken(
                  forceRefreshAfter401: true,
                  expiredToken: expired,
                ),
              );
        } else if (googleCfg.isDriveXlsxFile &&
            ref.read(appSettingsProvider).autoSyncOnWifi &&
            token != null &&
            token.isNotEmpty) {
          final file = File(session.excelFilePath);
          if (await file.exists()) {
            await authSvc.uploadWorkbookToDrive(
              fileName: state.excelPreview?.fileName ?? 'Smart_Scan_Sheet.xlsx',
              xlsxBytes: await file.readAsBytes(),
              existingDriveFileId: googleCfg.spreadsheetId,
              overrideToken: driveOverride,
            );
          }
        }
      } catch (_) {}
    }

    await loadAll(skipGoogleSilentAuth: true);
    return written;
  }

  Future<void> saveTableTemplate(String name, Map<int, ColumnRule> mapping) async {
    final session = state.activeSession;
    final tpl = TableTemplate(
      id: 'TTPL-${_uuid.v4().substring(0, 6)}',
      name: name,
      rowDividers: state.activeTableGrid.rowDividers,
      colDividers: state.activeTableGrid.colDividers,
      excelMapping: ExcelMapping(
        id: 'MAP-${_uuid.v4().substring(0, 6)}',
        filePath: session?.excelFilePath ?? '',
        sheetName: session?.sheetName ?? 'Sheet1',
        keyColumn: 'A',
        labelColumn: 'B',
        detectedColumnToExcel: mapping,
      ),
      createdAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveTableTemplate(tpl);
    await loadAll();
  }

  Future<GoogleAccountSession?> refreshGoogleAccount() async {
    final account =
        await ref.read(googleAuthServiceProvider).tryAutoSilentSignIn();
    if (account != null) {
      state = state.copyWith(googleAccount: account);
    }
    return account;
  }

  Future<GoogleAccountSession> signInGoogleAccount() async {
    final session =
        await ref.read(googleAuthServiceProvider).signInInteractive();
    var updatedCfg = state.googleExcelConfig;
    if (updatedCfg != null && session.accessToken.isNotEmpty) {
      updatedCfg = updatedCfg.copyWith(
        googleEmail: session.email,
        accessToken: session.accessToken,
      );
      await ref.read(googleSheetsServiceProvider).saveConfig(updatedCfg);
    }
    state = state.copyWith(
      googleAccount: session,
      googleExcelConfig: updatedCfg,
    );
    return session;
  }

  Future<GoogleAccountSession> authorizeGoogleDriveAndSheets() async {
    final session =
        await ref.read(googleAuthServiceProvider).authorizeDriveAndSheets();
    var updatedCfg = state.googleExcelConfig;
    if (updatedCfg != null && session.accessToken.isNotEmpty) {
      updatedCfg = updatedCfg.copyWith(
        googleEmail: session.email,
        accessToken: session.accessToken,
      );
      await ref.read(googleSheetsServiceProvider).saveConfig(updatedCfg);
    }
    state = state.copyWith(
      googleAccount: session,
      googleExcelConfig: updatedCfg,
    );
    return session;
  }

  Future<void> saveGoogleWebClientId(String clientId) {
    return ref.read(googleAuthServiceProvider).saveWebClientId(clientId);
  }

  Future<String?> readGoogleWebClientId() {
    return ref.read(googleAuthServiceProvider).readConfiguredWebClientId();
  }

  Future<void> signOutGoogleAccount() async {
    await ref.read(googleAuthServiceProvider).signOut();
    final cfg = state.googleExcelConfig;
    GoogleExcelAccountConfig? sanitizedCfg;
    if (cfg != null) {
      sanitizedCfg = GoogleExcelAccountConfig(
        googleEmail: cfg.googleEmail,
        spreadsheetId: cfg.spreadsheetId,
        sheetUrl: cfg.sheetUrl,
        sheetName: cfg.sheetName,
        localMirrorPath: cfg.localMirrorPath,
        accessToken: null,
        appsScriptWebhookUrl: cfg.appsScriptWebhookUrl,
        isOfflineMirror: cfg.isOfflineMirror,
        isDriveXlsxFile: cfg.isDriveXlsxFile,
        connectedAt: cfg.connectedAt,
      );
      await ref.read(googleSheetsServiceProvider).saveConfig(sanitizedCfg);
    }
    state = state.copyWith(
      clearGoogleAccount: true,
      googleExcelConfig: sanitizedCfg,
    );
  }

  Future<List<GoogleDriveFileEntry>> listMyDriveWorkbooks({
    String? searchQuery,
  }) async {
    final authSvc = ref.read(googleAuthServiceProvider);
    final driveOverride = (authSvc.currentSession?.hasDriveAccess == true)
        ? null
        : state.googleAccount?.accessToken;
    final list = await authSvc.listDriveWorkbooks(
      searchQuery: searchQuery,
      overrideToken: driveOverride,
    );
    final latest = authSvc.currentSession;
    if (latest != null && latest.accessToken != state.googleAccount?.accessToken) {
      state = state.copyWith(googleAccount: latest);
    }
    return list;
  }

  Future<GoogleSheetConnectOutcome> connectDriveWorkbook(
    GoogleDriveFileEntry file, {
    String? preferredSheetName,
  }) async {
    final authSvc = ref.read(googleAuthServiceProvider);
    final account = state.googleAccount ?? await authSvc.tryAutoSilentSignIn();
    final driveOverride = (authSvc.currentSession?.hasDriveAccess == true)
        ? null
        : account?.accessToken;
    final bytes = await authSvc.downloadDriveWorkbookBytes(
      file,
      overrideToken: driveOverride,
    );
    final latestSession = authSvc.currentSession ?? account;
    final token =
        latestSession?.accessToken ?? await authSvc.getValidAccessToken();
    final email = latestSession?.email ??
        state.googleExcelConfig?.googleEmail ??
        'user@gmail.com';
    final outcome = await ref
        .read(googleSheetsServiceProvider)
        .connectFromDriveBytes(
          googleEmail: email,
          driveFileId: file.id,
          fileName: file.name,
          bytes: bytes,
          isDriveXlsxFile: !file.isGoogleSpreadsheet,
          preferredSheetName: preferredSheetName,
          accessToken: token,
        );
    final policy = await _resolvePolicyFor(
      excelFilePath: outcome.config.localMirrorPath,
      sheetLabel: outcome.preview.fileName,
      googleCfg: outcome.config,
    );
    final current = state.activeSession;
    if (current != null) {
      await ref.read(storageRepositoryProvider).saveSession(
            current.copyWith(
              title: file.name,
              excelFilePath: outcome.config.localMirrorPath,
              sheetName: outcome.preview.activeSheet,
              keyColumnLetter: outcome.preview.keyColumnLetter,
              targetColumn:
                  outcome.preview.suggestedTargetColumnLetter ?? current.targetColumn,
              updatedAt: DateTime.now(),
            ),
          );
    } else {
      await createOrActivateSession(
        title: file.name,
        excelFilePath: outcome.config.localMirrorPath,
        sheetName: outcome.preview.activeSheet,
        targetColumn: outcome.preview.suggestedTargetColumnLetter ?? 'A',
        keyColumnLetter: outcome.preview.keyColumnLetter,
        valueType: ColumnValueType.text,
        mode: ScanMode.table,
      );
    }
    state = state.copyWith(
      excelPreview: outcome.preview,
      googleExcelConfig: outcome.config,
      activeSheetPolicy: policy,
    );
    await loadAll();
    return outcome;
  }

  /// Directly edits any cell (header or data row) in the active workbook and
  /// pushes the change back to Google Drive `.xlsx` or Google Sheets if linked.
  Future<ExcelWorkbookPreview> updateWorkbookCellAndSync({
    required int rowIndex,
    required int colIndex,
    required String newValue,
    String? sheetName,
  }) async {
    final activePreview = state.excelPreview;
    final filePath = activePreview?.filePath ?? state.activeSession?.excelFilePath;
    if (filePath == null || filePath.isEmpty) {
      throw StateError('No active Excel workbook open.');
    }
    _assertCanEditActiveSheet();

    final targetSheet = sheetName ?? activePreview?.activeSheet ?? 'Sheet1';
    final updatedPreview = await ref.read(excelServiceProvider).updateCellDirect(
          filePath: filePath,
          sheetName: targetSheet,
          rowIndex: rowIndex,
          colIndex: colIndex,
          value: newValue,
        );
    state = state.copyWith(excelPreview: updatedPreview);

    final googleCfg = state.googleExcelConfig;
    if (googleCfg != null && googleCfg.localMirrorPath == filePath) {
      try {
        final authSvc = ref.read(googleAuthServiceProvider);
        final token = state.googleAccount?.accessToken ??
            await authSvc.getValidAccessToken();
        if (googleCfg.isDriveXlsxFile && token != null && token.isNotEmpty) {
          final driveOverride =
              (authSvc.currentSession?.hasDriveAccess == true) ? null : token;
          await authSvc.uploadWorkbookToDrive(
            fileName: updatedPreview.fileName,
            xlsxBytes: await File(filePath).readAsBytes(),
            existingDriveFileId: googleCfg.spreadsheetId,
            overrideToken: driveOverride,
          );
        } else if (!googleCfg.isDriveXlsxFile &&
            (token != null && token.isNotEmpty || googleCfg.supportsLiveWriteBack)) {
          await ref.read(googleSheetsServiceProvider).pushCellUpdateToGoogleSheet(
                config: googleCfg.copyWith(sheetName: updatedPreview.activeSheet),
                rowKey: '',
                rowLabel: '',
                targetColumnLetter: ExcelService.indexToColumnLetter(colIndex),
                value: newValue,
                excelRowIndex: rowIndex,
                overrideAccessToken: token,
                onRefreshToken: (expired) => authSvc.getValidAccessToken(
                  forceRefreshAfter401: true,
                  expiredToken: expired,
                ),
              );
        }
      } catch (_) {}
    }

    return updatedPreview;
  }

  /// Applies custom font, text size, bold, italic, underline, or text color
  /// ONLY to the selected [cells] in the active workbook.
  Future<ExcelWorkbookPreview> updateWorkbookCellsStyle({
    required List<({int rowIndex, int colIndex})> cells,
    String? sheetName,
    String? fontFamily,
    int? fontSize,
    bool? bold,
    bool? italic,
    bool? underline,
    String? fontColorHex,
    bool clearFontColor = false,
    bool resetToSheetDefault = false,
  }) async {
    final activePreview = state.excelPreview;
    final filePath = activePreview?.filePath ?? state.activeSession?.excelFilePath;
    if (filePath == null || filePath.isEmpty) {
      throw StateError('No active Excel workbook open.');
    }
    _assertCanEditActiveSheet();

    final targetSheet = sheetName ?? activePreview?.activeSheet ?? 'Sheet1';
    final updatedPreview = await ref.read(excelServiceProvider).updateCellsStyle(
          filePath: filePath,
          sheetName: targetSheet,
          cells: cells,
          fontFamily: fontFamily,
          fontSize: fontSize,
          bold: bold,
          italic: italic,
          underline: underline,
          fontColorHex: fontColorHex,
          clearFontColor: clearFontColor,
          resetToSheetDefault: resetToSheetDefault,
        );
    state = state.copyWith(excelPreview: updatedPreview);

    final googleCfg = state.googleExcelConfig;
    if (googleCfg != null &&
        googleCfg.localMirrorPath == filePath &&
        googleCfg.isDriveXlsxFile) {
      try {
        final authSvc = ref.read(googleAuthServiceProvider);
        final token = state.googleAccount?.accessToken ??
            await authSvc.getValidAccessToken();
        if (token != null && token.isNotEmpty) {
          final driveOverride =
              (authSvc.currentSession?.hasDriveAccess == true) ? null : token;
          await authSvc.uploadWorkbookToDrive(
            fileName: updatedPreview.fileName,
            xlsxBytes: await File(filePath).readAsBytes(),
            existingDriveFileId: googleCfg.spreadsheetId,
            overrideToken: driveOverride,
          );
        }
      } catch (_) {}
    }
    return updatedPreview;
  }

  /// Appends a manual row inside the Excel editor and syncs back to Drive/Sheets.
  Future<ExcelWorkbookPreview> addManualWorkbookRow({
    required Map<String, String> columnValues,
    String? sheetName,
  }) async {
    final activePreview = state.excelPreview;
    final filePath = activePreview?.filePath ?? state.activeSession?.excelFilePath;
    if (filePath == null || filePath.isEmpty) {
      throw StateError('No active Excel workbook open.');
    }
    _assertCanEditActiveSheet();

    final targetSheet = sheetName ?? activePreview?.activeSheet ?? 'Sheet1';
    final types = <String, ColumnValueType>{
      for (final e in columnValues.entries)
        e.key: double.tryParse(e.value.trim()) != null
            ? ColumnValueType.number
            : ColumnValueType.text,
    };
    await ref.read(excelServiceProvider).appendColumnValuesRow(
          filePath: filePath,
          sheetName: targetSheet,
          columnValues: columnValues,
          columnTypes: types,
        );
    final updatedPreview = await ref
        .read(excelServiceProvider)
        .inspectWorkbook(filePath, preferredSheet: targetSheet);
    state = state.copyWith(excelPreview: updatedPreview);

    await _pushLiveToGoogleIfConnected(
      filePath: filePath,
      sheetName: updatedPreview.activeSheet,
      rowKey: columnValues.values.isNotEmpty ? columnValues.values.first : '',
      rowLabel: '',
      targetColumn: columnValues.keys.isNotEmpty ? columnValues.keys.first : 'A',
      confirmedValue: columnValues.values.isNotEmpty ? columnValues.values.last : '',
      writtenRow: null,
      keyCol: updatedPreview.keyColumnLetter,
      multiColumnValues: columnValues,
    );

    return updatedPreview;
  }

  /// Creates a brand-new active Excel workbook containing only
  /// [selectedColumnIndices] extracted from [sourceFilePath] and activates it.
  Future<ExcelWorkbookPreview> createNewWorkbookFromColumns({
    required String sourceFilePath,
    required String sourceSheetName,
    required List<int> selectedColumnIndices,
    required String newTitle,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    try {
      final rawFmt =
          await ref.read(authSecurityServiceProvider).readExcelFormattingJson();
      if (rawFmt != null && rawFmt.isNotEmpty) {
        final opts = ExcelFormattingOptions.fromJson(
          jsonDecode(rawFmt) as Map<String, dynamic>,
        );
        excelSvc.defaultFormatting = opts;
        ref.read(appSettingsProvider.notifier).setExcelFormatting(opts);
      }
    } catch (_) {}
    final newPath = await excelSvc.createWorkbookFromSelectedColumns(
      sourceFilePath: sourceFilePath,
      sourceSheetName: sourceSheetName,
      selectedColumnIndices: selectedColumnIndices,
      newTitle: newTitle,
      newSheetName: sourceSheetName,
      userFolderId: ref.read(authProvider).user?.id,
    );
    final newPreview = await excelSvc.inspectWorkbook(
      newPath,
      preferredSheet: sourceSheetName,
    );

    final current = state.activeSession;
    if (current != null) {
      await ref.read(storageRepositoryProvider).saveSession(
            current.copyWith(
              title: newPreview.fileName,
              excelFilePath: newPath,
              sheetName: newPreview.activeSheet,
              keyColumnLetter: newPreview.keyColumnLetter,
              targetColumn:
                  newPreview.suggestedTargetColumnLetter ?? current.targetColumn,
              updatedAt: DateTime.now(),
            ),
          );
    } else {
      await createOrActivateSession(
        title: newPreview.fileName,
        excelFilePath: newPath,
        sheetName: newPreview.activeSheet,
        targetColumn: newPreview.suggestedTargetColumnLetter ?? 'A',
        keyColumnLetter: newPreview.keyColumnLetter,
        valueType: ColumnValueType.text,
        mode: ScanMode.table,
      );
    }

    final policy = await _resolvePolicyFor(
      excelFilePath: newPath,
      sheetLabel: newPreview.fileName,
      googleCfg: state.googleExcelConfig,
    );
    state = state.copyWith(
      excelPreview: newPreview,
      activeSheetPolicy: policy,
    );
    await loadAll();
    return newPreview;
  }

  Future<String> syncActiveWorkbookToGoogleDrive({
    bool convertToGoogleSheet = false,
  }) async {
    final authSvc = ref.read(googleAuthServiceProvider);
    final account = state.googleAccount ?? await authSvc.tryAutoSilentSignIn();
    final token = (account?.accessToken.isNotEmpty ?? false)
        ? account!.accessToken
        : await authSvc.getValidAccessToken();
    if (token == null || token.isEmpty) {
      if (account != null && !account.hasDriveAccess) {
        throw const GoogleAuthException(
          'Signed in to Google, but Drive & Excel scope is not granted yet. Tap "Grant Drive Access".',
          requiresScopeAuthorization: true,
        );
      }
      throw const GoogleAuthException(
        'Please sign in with your Google Account first.',
        requiresScopeAuthorization: true,
      );
    }

    final filePath =
        state.excelPreview?.filePath ?? state.activeSession?.excelFilePath;
    if (filePath == null || !await File(filePath).exists()) {
      throw const GoogleAuthException('No local .xlsx workbook found to upload.');
    }

    final fileName = state.excelPreview?.fileName ??
        filePath.split('/').last.split('\\').last;
    final existingDriveId = (!convertToGoogleSheet &&
            state.googleExcelConfig?.isDriveXlsxFile == true)
        ? state.googleExcelConfig?.spreadsheetId
        : null;
    final driveOverride =
        (authSvc.currentSession?.hasDriveAccess == true) ? null : token;
    final driveId = await authSvc.uploadWorkbookToDrive(
      fileName: fileName,
      xlsxBytes: await File(filePath).readAsBytes(),
      existingDriveFileId: existingDriveId,
      overrideToken: driveOverride,
      convertToGoogleSheet: convertToGoogleSheet,
    );

    final latestAcc = authSvc.currentSession ?? account;
    final latestToken =
        (latestAcc != null && latestAcc.accessToken.isNotEmpty)
            ? latestAcc.accessToken
            : token;
    if (latestAcc != null) {
      final newCfg = GoogleExcelAccountConfig(
        googleEmail: latestAcc.email,
        spreadsheetId: driveId,
        sheetUrl: convertToGoogleSheet
            ? 'https://docs.google.com/spreadsheets/d/$driveId/edit'
            : 'https://drive.google.com/file/d/$driveId/view',
        sheetName: state.excelPreview?.activeSheet ?? 'Sheet1',
        localMirrorPath: filePath,
        accessToken: latestToken,
        isOfflineMirror: false,
        isDriveXlsxFile: !convertToGoogleSheet,
        connectedAt: DateTime.now(),
      );
      await ref.read(googleSheetsServiceProvider).saveConfig(newCfg);
      state = state.copyWith(
        googleAccount: latestAcc,
        googleExcelConfig: newCfg,
      );
    }

    try {
      await runCloudSync(CloudProviderType.googleDrive);
    } catch (_) {}
    return driveId;
  }

  Future<SyncSummary> runCloudSync(CloudProviderType provider) async {
    final summary = await ref
        .read(syncBackupRepositoryProvider)
        .runEncryptedBackupAndSync(provider);
    await loadAll();
    return summary;
  }

  /// Processes queued offline Google Sheet/Drive changes and pulls the latest
  /// remote workbook copy when online.
  Future<({int pushed, int pending})> processPendingSyncQueue() async {
    final storage = ref.read(storageRepositoryProvider);
    final pending = await storage.getPendingSyncItems();
    var pushed = 0;

    final googleCfg = state.googleExcelConfig;
    final authSvc = ref.read(googleAuthServiceProvider);
    final token =
        state.googleAccount?.accessToken ?? await authSvc.getValidAccessToken();

    if (googleCfg != null && token != null && token.isNotEmpty) {
      if (googleCfg.isDriveXlsxFile) {
        final f = File(googleCfg.localMirrorPath);
        if (await f.exists()) {
          try {
            await authSvc.uploadWorkbookToDrive(
              fileName: state.excelPreview?.fileName ?? 'Smart_Scan_Sheet.xlsx',
              xlsxBytes: await f.readAsBytes(),
              existingDriveFileId: googleCfg.spreadsheetId,
              overrideToken: token,
            );
            for (final item in pending) {
              await storage.markSyncItemCompleted(item.id);
              pushed++;
            }
          } catch (e) {
            for (final item in pending) {
              await storage.updateSyncItemFailure(
                id: item.id,
                retryCount: item.retryCount + 1,
                lastError: e.toString(),
              );
            }
          }
        }
      } else {
        final sheetsSvc = ref.read(googleSheetsServiceProvider);
        for (final item in pending) {
          if (item.payloadType != 'result') continue;
          final match = state.activeSessionResults
              .where((r) => r.id == item.referenceId)
              .toList();
          if (match.isEmpty) continue;
          final r = match.first;
          final ok = await sheetsSvc.pushCellUpdateToGoogleSheet(
            config: googleCfg,
            rowKey: r.rowKey,
            rowLabel: r.rowLabel,
            targetColumnLetter: r.targetColumn,
            value: r.confirmedValue,
            excelRowIndex: r.excelRowIndex,
            overrideAccessToken: token,
            onRefreshToken: (expired) => authSvc.getValidAccessToken(
              forceRefreshAfter401: true,
              expiredToken: expired,
            ),
          );
          if (ok) {
            await storage.markSyncItemCompleted(item.id);
            pushed++;
          } else {
            await storage.updateSyncItemFailure(
              id: item.id,
              retryCount: item.retryCount + 1,
              lastError: 'Google Sheets sync failed or offline',
            );
          }
        }
      }
    }

    final remaining = await storage.getPendingSyncItems();
    state = state.copyWith(pendingSyncCount: remaining.length);
    return (pushed: pushed, pending: remaining.length);
  }

  /// Restores sessions, scan results, templates & audit entries from an
  /// AES-256 encrypted `.smsbackup.enc` archive.
  Future<RestoreBackupSummary> restoreFromEncryptedBackupFile(
    Uint8List encryptedBytes,
  ) async {
    final summary = await ref
        .read(syncBackupRepositoryProvider)
        .restoreFromEncryptedBackup(encryptedBytes);
    await loadAll();
    return summary;
  }

  ExcelWorkbookPreview _requireEditablePreview() {
    final preview = state.excelPreview;
    if (preview == null) {
      throw StateError('No active Excel workbook open.');
    }
    _assertCanEditActiveSheet();
    return preview;
  }

  Future<ExcelWorkbookPreview> applyFormulaTotalRow({
    required List<int> numericColumnIndices,
    FormulaSummaryKind kind = FormulaSummaryKind.sum,
    String? rowLabel,
  }) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .addFormulaTotalRow(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          numericColumnIndices: numericColumnIndices,
          kind: kind,
          rowLabel: rowLabel,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }

  /// #6 Appends Marksheet `Result` (`PASS`/`FAIL`), `Grade`, `Rank`, and
  /// optional `Class_Summary` Excel formulas for a selected numeric marks column.
  Future<ExcelWorkbookPreview> applyMarksheetResultFormulas({
    required int marksColIndex,
    double passMark = 35.0,
    double maxMark = 100.0,
    bool addSummaryTab = true,
  }) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .addMarksheetResultFormulas(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          marksColIndex: marksColIndex,
          passMark: passMark,
          maxMark: maxMark,
          addSummaryTab: addSummaryTab,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }

  /// #3 Team Live Sync: pushes pending local scans and pulls latest shared
  /// Google Sheet rows so multiple staff scanning on different phones stay synced.
  Future<({int pushed, ExcelWorkbookPreview? preview, String message})>
      syncTeamWorkbookWithGoogle() async {
    final googleCfg = state.googleExcelConfig;
    if (googleCfg == null) {
      return (
        pushed: 0,
        preview: state.excelPreview,
        message: 'Connect a Google Sheet first to sync with your team.',
      );
    }
    final syncOutcome = await processPendingSyncQueue();
    final authSvc = ref.read(googleAuthServiceProvider);
    final freshToken = state.googleAccount?.accessToken ??
        await authSvc.getValidAccessToken();
    if (!googleCfg.isDriveXlsxFile &&
        freshToken != null &&
        freshToken.isNotEmpty) {
      try {
        final updatedCfg = googleCfg.copyWith(accessToken: freshToken);
        final remoteRows = await ref
            .read(googleSheetsServiceProvider)
            .fetchTabRows(updatedCfg.sheetName);
        if (remoteRows.length > 1) {
          final headers = remoteRows.first;
          final active = state.excelPreview;
          if (active != null) {
            final keyIdx = ExcelService.columnLetterToIndex(active.keyColumnLetter);
            final excelSvc = ref.read(excelServiceProvider);
            for (final row in remoteRows.skip(1)) {
              if (row.every((c) => c.trim().isEmpty)) continue;
              final key = keyIdx < row.length ? row[keyIdx].trim() : '';
              final colMap = <String, String>{};
              for (var c = 0; c < row.length; c++) {
                if (row[c].trim().isNotEmpty) {
                  colMap[ExcelService.indexToColumnLetter(c)] = row[c].trim();
                }
              }
              if (colMap.isEmpty) continue;
              await excelSvc.appendColumnValuesRow(
                filePath: active.filePath,
                sheetName: active.activeSheet,
                columnValues: colMap,
                columnHeaders: {
                  for (var c = 0; c < headers.length; c++)
                    if (headers[c].trim().isNotEmpty)
                      ExcelService.indexToColumnLetter(c): headers[c].trim(),
                },
                rowKey: key,
                keyColumnLetter: active.keyColumnLetter,
                matchByKey: key.isNotEmpty,
              );
            }
          }
        }
      } catch (_) {}
    }
    await loadAll(skipGoogleSilentAuth: true);
    return (
      pushed: syncOutcome.pushed,
      preview: state.excelPreview,
      message:
          'Team Sync complete (${syncOutcome.pushed} pushed • ${state.excelPreview?.totalDataRows ?? 0} total rows)',
    );
  }

  Future<ExcelWorkbookPreview> addCalculatedFormulaColumn({
    required String newColumnHeader,
    required CalculatedColumnFormula operation,
    required int colAIndex,
    int? colBIndex,
    double taxPercent = 18.0,
  }) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .addCalculatedFormulaColumn(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          newColumnHeader: newColumnHeader,
          operation: operation,
          colAIndex: colAIndex,
          colBIndex: colBIndex,
          taxPercent: taxPercent,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  Future<MagicCleanResult> runMagicClean({
    bool removeDuplicates = true,
    bool trimWhitespace = true,
    CleanTextCase caseMode = CleanTextCase.none,
    bool normalizeDatesIso = true,
    bool stripCurrencyFromNumbers = true,
    int? splitColumnIndex,
    String splitDelimiter = '-',
  }) async {
    final active = _requireEditablePreview();
    final res = await ref
        .read(excelAutomationServiceProvider)
        .cleanAndDeduplicateSheet(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          removeDuplicates: removeDuplicates,
          trimWhitespace: trimWhitespace,
          caseMode: caseMode,
          normalizeDatesIso: normalizeDatesIso,
          stripCurrencyFromNumbers: stripCurrencyFromNumbers,
          splitColumnIndex: splitColumnIndex,
          splitDelimiter: splitDelimiter,
        );
    state = state.copyWith(excelPreview: res.preview);
    return res;
  }

  Future<({int affectedCells, ExcelWorkbookPreview preview})>
      runBulkColumnTransform({
    required int columnIndex,
    required BulkColumnAction action,
    String fillValue = '',
    String findText = '',
    String replaceText = '',
    bool caseSensitive = true,
  }) async {
    final active = _requireEditablePreview();
    final res = await ref
        .read(excelAutomationServiceProvider)
        .bulkTransformColumn(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          columnIndex: columnIndex,
          action: action,
          fillValue: fillValue,
          findText: findText,
          replaceText: replaceText,
          caseSensitive: caseSensitive,
        );
    state = state.copyWith(excelPreview: res.preview);
    return res;
  }

  Future<ExcelWorkbookPreview> savePivotSummaryTab(
    PivotSummaryResult summary,
  ) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .savePivotSummaryTab(
          filePath: active.filePath,
          summary: summary,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  Future<({List<String> createdTabs, ExcelWorkbookPreview preview})>
      splitActiveSheetByColumn(int groupColumnIndex) async {
    final active = _requireEditablePreview();
    final res = await ref
        .read(excelAutomationServiceProvider)
        .splitSheetIntoTabsByColumn(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          groupColumnIndex: groupColumnIndex,
        );
    state = state.copyWith(excelPreview: res.preview);
    return res;
  }

  Future<({String filePath, ExcelWorkbookPreview preview, int totalMergedRows})>
      mergeWorkbooksAndActivate({
    required List<String> sourceFilePaths,
    required String outputTitle,
    bool includeSourceColumn = true,
  }) async {
    final res = await ref
        .read(excelAutomationServiceProvider)
        .mergeWorkbooksToMaster(
          sourceFilePaths: sourceFilePaths,
          outputTitle: outputTitle,
          includeSourceColumn: includeSourceColumn,
        );
    await loadWorkbookFromPath(
      res.filePath,
      preferredSheet: res.preview.activeSheet,
    );
    return res;
  }

  Future<({int updatedRows, ExcelWorkbookPreview preview})>
      applyVlookupFillFromSecondary({
    required String secondaryPath,
    String? secondarySheet,
    required int primaryKeyCol,
    required int secondaryKeyCol,
    required int secondarySourceCol,
    String? targetHeaderName,
    int? existingPrimaryTargetCol,
  }) async {
    final active = _requireEditablePreview();
    final res = await ref
        .read(excelAutomationServiceProvider)
        .applyLookupFillToPrimary(
          primaryPath: active.filePath,
          primarySheet: active.activeSheet,
          primaryKeyCol: primaryKeyCol,
          secondaryPath: secondaryPath,
          secondarySheet: secondarySheet,
          secondaryKeyCol: secondaryKeyCol,
          secondarySourceCol: secondarySourceCol,
          targetHeaderName: targetHeaderName,
          existingPrimaryTargetCol: existingPrimaryTargetCol,
        );
    state = state.copyWith(excelPreview: res.preview);
    return res;
  }

  Future<ExcelWorkbookPreview> deleteSheetRow(int sheetRowIndex) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .deleteRowAt(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          sheetRowIndex: sheetRowIndex,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  Future<ExcelWorkbookPreview> duplicateSheetRow(int sheetRowIndex) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .duplicateRowAt(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          sheetRowIndex: sheetRowIndex,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  Future<ExcelWorkbookPreview> addColumnToActiveSheet(
    String headerName, {
    String defaultValue = '',
  }) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .addColumnToSheet(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          headerName: headerName,
          defaultValue: defaultValue,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  Future<ExcelWorkbookPreview> deleteColumnFromActiveSheet(
    int columnIndex,
  ) async {
    final active = _requireEditablePreview();
    final updated = await ref
        .read(excelAutomationServiceProvider)
        .deleteColumnFromSheet(
          filePath: active.filePath,
          sheetName: active.activeSheet,
          columnIndex: columnIndex,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  Future<({int addedCount, ExcelWorkbookPreview preview})>
      appendBatchRowsToActiveSheet(List<List<String>> rows) async {
    final active = _requireEditablePreview();
    final nonEmpty = rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
    if (nonEmpty.isEmpty) {
      return (addedCount: 0, preview: active);
    }
    final maxCols = nonEmpty.fold<int>(
      active.headers.length,
      (p, r) => r.length > p ? r.length : p,
    );
    final mapping = <int, ColumnRule>{};
    for (var c = 0; c < maxCols; c++) {
      final header = c < active.headers.length && active.headers[c].trim().isNotEmpty
          ? active.headers[c].trim()
          : 'Column ${ExcelService.indexToColumnLetter(c)}';
      final isNumeric = nonEmpty.any(
        (r) =>
            c < r.length &&
            ExcelAutomationService.tryParseFlexibleNumber(r[c]) != null,
      );
      mapping[c] = ColumnRule(
        excelColumnLetter: ExcelService.indexToColumnLetter(c),
        headerName: header,
        valueType: isNumeric ? ColumnValueType.number : ColumnValueType.text,
      );
    }
    final excelSvc = ref.read(excelServiceProvider);
    try {
      final rawFmt =
          await ref.read(authSecurityServiceProvider).readExcelFormattingJson();
      if (rawFmt != null && rawFmt.isNotEmpty) {
        final opts = ExcelFormattingOptions.fromJson(
          jsonDecode(rawFmt) as Map<String, dynamic>,
        );
        excelSvc.defaultFormatting = opts;
        ref.read(appSettingsProvider.notifier).setExcelFormatting(opts);
      }
    } catch (_) {}
    final written = await excelSvc.writeTableRows(
      filePath: active.filePath,
      sheetName: active.activeSheet,
      tableRows: nonEmpty,
      columnMapping: mapping,
    );
    final updated = await excelSvc.inspectWorkbook(
      active.filePath,
      preferredSheet: active.activeSheet,
    );
    state = state.copyWith(excelPreview: updated);
    return (addedCount: written, preview: updated);
  }

  Future<ExcelWorkbookPreview?> undoActiveWorkbookEdit() async {
    final entry = await ref.read(excelServiceProvider).undoLastWrite();
    if (entry == null) return null;
    final updated = await ref.read(excelServiceProvider).inspectWorkbook(
          entry.filePath,
          preferredSheet: entry.sheetName,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  Future<ExcelWorkbookPreview?> redoActiveWorkbookEdit() async {
    final entry = await ref.read(excelServiceProvider).redoLastWrite();
    if (entry == null) return null;
    final updated = await ref.read(excelServiceProvider).inspectWorkbook(
          entry.filePath,
          preferredSheet: entry.sheetName,
        );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }


  /// Updates Excel font family, header color / Normal White style, persists
  /// the preference, and optionally re-styles the active `.xlsx` workbook.
  Future<ExcelWorkbookPreview?> updateExcelFormatting(
    ExcelFormattingOptions opts, {
    bool applyToActiveWorkbook = true,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    excelSvc.defaultFormatting = opts;
    ref.read(appSettingsProvider.notifier).setExcelFormatting(opts);
    await ref
        .read(authSecurityServiceProvider)
        .saveExcelFormattingJson(jsonEncode(opts.toJson()));

    final active = state.excelPreview;
    if (!applyToActiveWorkbook || active == null) return active;
    final updated = await excelSvc.reformatWorkbook(
      filePath: active.filePath,
      sheetName: active.activeSheet,
      formatting: opts,
    );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }

}

final workspaceProvider =
    NotifierProvider<WorkspaceNotifier, ScanWorkspaceState>(
  WorkspaceNotifier.new,
);

class BatchUploadItemInput {
  final String? sourcePath;
  final Uint8List? bytes;
  final String originalFileName;

  const BatchUploadItemInput({
    this.sourcePath,
    this.bytes,
    required this.originalFileName,
  });
}

class BatchWorkbookUploadItem {
  final ScanSession session;
  final ExcelWorkbookPreview preview;

  const BatchWorkbookUploadItem({
    required this.session,
    required this.preview,
  });
}

class BatchWorkbookUploadResult {
  final List<BatchWorkbookUploadItem> imported;
  final Map<String, String> failed;

  const BatchWorkbookUploadResult({
    required this.imported,
    required this.failed,
  });

  ExcelWorkbookPreview? get lastPreview =>
      imported.isEmpty ? null : imported.last.preview;
}
