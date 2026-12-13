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
import '../../data/services/ai_assistant_service.dart';
import '../../data/services/auth_security_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_sheets_service.dart';
import '../../data/services/image_processing_service.dart';
import '../../data/services/ocr_service.dart';
import '../../data/services/omr_auto_grader_service.dart';
import '../../data/services/pdf_report_service.dart';
import '../../data/services/permission_service.dart';
import '../../data/services/sheet_access_service.dart';
import '../../data/services/table_detector_service.dart';
import '../../data/services/tts_voice_service.dart';
import '../../domain/entities/academic.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../../domain/entities/user.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/services/future_hooks.dart';
import '../../domain/services/result_engine.dart';
import '../../domain/services/validation_engine.dart';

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

final resultEngineProvider = Provider<ResultEngine>((ref) {
  return ResultEngine();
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

final excelServiceProvider = Provider<ExcelService>((ref) {
  return ExcelService();
});

final googleSheetsServiceProvider = Provider<GoogleSheetsService>((ref) {
  return GoogleSheetsService(
    ref.watch(excelServiceProvider),
    ref.watch(authSecurityServiceProvider),
  );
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
  return SyncBackupRepository(
    ref.watch(storageRepositoryProvider),
    ref.watch(authSecurityServiceProvider),
  );
});

final aiAssistantServiceProvider = Provider<AiAssistantService>((ref) {
  return AiAssistantService();
});

final omrAutoGraderServiceProvider = Provider<OmrAutoGraderService>((ref) {
  return OmrAutoGraderService();
});

final performancePredictorProvider =
    Provider<WeightedTrendPerformancePredictor>((ref) {
  return WeightedTrendPerformancePredictor();
});

final multiInstitutionAdapterProvider = Provider<MultiInstitutionAdapter>((ref) {
  return SqliteMultiInstitutionAdapter(ref.watch(storageRepositoryProvider));
});

// ---------------------------------------------------------------------------
// App Preferences: Theme & Locale & Institution
// ---------------------------------------------------------------------------

class LocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() => const Locale('en');

  void setLocale(Locale locale) => state = locale;

  void toggleLanguage() {
    state = state.languageCode == 'en'
        ? const Locale('ta')
        : const Locale('en');
  }
}

final localeProvider = NotifierProvider<LocaleNotifier, Locale>(
  LocaleNotifier.new,
);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.light;

  void setThemeMode(ThemeMode mode) => state = mode;

  void toggle() {
    state = state == ThemeMode.light ? ThemeMode.dark : ThemeMode.light;
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ColorPaletteNotifier extends Notifier<AppColorPalette> {
  @override
  AppColorPalette build() => AppColorPalette.royalBlue;

  void setPalette(AppColorPalette palette) => state = palette;
}

final colorPaletteProvider =
    NotifierProvider<ColorPaletteNotifier, AppColorPalette>(
  ColorPaletteNotifier.new,
);

class AppSettingsState {
  final bool autoVoiceConfirm;
  final bool autoCaptureDefault;
  final bool darkHallDefault;
  final bool autoFixLowLight;
  final bool encryptProofImages;
  final bool autoSyncOnWifi;
  final bool largeFontAccessibility;
  final AiProviderMode aiProviderMode;
  final String aiModelName;
  final bool aiReplyInTamil;
  final String institutionName;
  final String institutionCode;
  final String institutionAddress;

  const AppSettingsState({
    this.autoVoiceConfirm = true,
    this.autoCaptureDefault = false,
    this.darkHallDefault = false,
    this.autoFixLowLight = true,
    this.encryptProofImages = true,
    this.autoSyncOnWifi = true,
    this.largeFontAccessibility = false,
    this.aiProviderMode = AiProviderMode.offlineSmart,
    this.aiModelName = 'gpt-4o-mini',
    this.aiReplyInTamil = false,
    this.institutionName = 'Sri Murugan Autonomous College of Engineering',
    this.institutionCode = 'SMCE-4120',
    this.institutionAddress = 'Coimbatore, Tamil Nadu 641014',
  });

  AppSettingsState copyWith({
    bool? autoVoiceConfirm,
    bool? autoCaptureDefault,
    bool? darkHallDefault,
    bool? autoFixLowLight,
    bool? encryptProofImages,
    bool? autoSyncOnWifi,
    bool? largeFontAccessibility,
    AiProviderMode? aiProviderMode,
    String? aiModelName,
    bool? aiReplyInTamil,
    String? institutionName,
    String? institutionCode,
    String? institutionAddress,
  }) {
    return AppSettingsState(
      autoVoiceConfirm: autoVoiceConfirm ?? this.autoVoiceConfirm,
      autoCaptureDefault: autoCaptureDefault ?? this.autoCaptureDefault,
      darkHallDefault: darkHallDefault ?? this.darkHallDefault,
      autoFixLowLight: autoFixLowLight ?? this.autoFixLowLight,
      encryptProofImages: encryptProofImages ?? this.encryptProofImages,
      autoSyncOnWifi: autoSyncOnWifi ?? this.autoSyncOnWifi,
      largeFontAccessibility:
          largeFontAccessibility ?? this.largeFontAccessibility,
      aiProviderMode: aiProviderMode ?? this.aiProviderMode,
      aiModelName: aiModelName ?? this.aiModelName,
      aiReplyInTamil: aiReplyInTamil ?? this.aiReplyInTamil,
      institutionName: institutionName ?? this.institutionName,
      institutionCode: institutionCode ?? this.institutionCode,
      institutionAddress: institutionAddress ?? this.institutionAddress,
    );
  }
}

class AppSettingsNotifier extends Notifier<AppSettingsState> {
  @override
  AppSettingsState build() => const AppSettingsState();

  void setAutoVoiceConfirm(bool v) =>
      state = state.copyWith(autoVoiceConfirm: v);

  void setAutoCaptureDefault(bool v) =>
      state = state.copyWith(autoCaptureDefault: v);

  void setDarkHallDefault(bool v) =>
      state = state.copyWith(darkHallDefault: v);

  void setAutoFixLowLight(bool v) =>
      state = state.copyWith(autoFixLowLight: v);

  void setEncryptProofImages(bool v) =>
      state = state.copyWith(encryptProofImages: v);

  void setAutoSyncOnWifi(bool v) =>
      state = state.copyWith(autoSyncOnWifi: v);

  void setLargeFontAccessibility(bool v) =>
      state = state.copyWith(largeFontAccessibility: v);

  void setAiProviderMode(AiProviderMode mode) {
    final defaultModel = mode == AiProviderMode.googleGemini
        ? 'gemini-2.5-flash'
        : (mode == AiProviderMode.openAiChatGpt
            ? 'gpt-4o-mini'
            : 'on-device-exam-ai');
    state = state.copyWith(aiProviderMode: mode, aiModelName: defaultModel);
  }

  void setAiModelName(String model) =>
      state = state.copyWith(aiModelName: model.trim());

  void setAiReplyInTamil(bool v) =>
      state = state.copyWith(aiReplyInTamil: v);

  void updateInstitution({
    required String name,
    required String code,
    required String address,
  }) {
    state = state.copyWith(
      institutionName: name.trim().isEmpty ? state.institutionName : name.trim(),
      institutionCode: code.trim().isEmpty ? state.institutionCode : code.trim(),
      institutionAddress:
          address.trim().isEmpty ? state.institutionAddress : address.trim(),
    );
  }
}

final appSettingsProvider =
    NotifierProvider<AppSettingsNotifier, AppSettingsState>(
  AppSettingsNotifier.new,
);

final institutionProvider = Provider<InstitutionConfig>((ref) {
  final ws = ref.watch(workspaceProvider);
  if (ws.activeInstitution != null) {
    return ws.activeInstitution!;
  }
  final settings = ref.watch(appSettingsProvider);
  return InstitutionConfig(
    id: 'INST-001',
    name: settings.institutionName,
    code: settings.institutionCode,
    address: settings.institutionAddress,
  );
});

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
    this.biometricLockEnabled = true,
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

  Future<void> restoreSession() async {
    final storage = ref.read(storageRepositoryProvider);
    await storage.initialize();
    final sec = ref.read(authSecurityServiceProvider);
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

  Future<bool> login({
    required Role role,
    required String name,
    required String department,
    required String pin,
    bool skipPinViaBiometric = false,
  }) async {
    final lockEnabled = state.biometricLockEnabled;
    state = AuthState(
      isLoading: true,
      biometricLockEnabled: lockEnabled,
    );
    final auth = ref.read(authSecurityServiceProvider);

    if (!skipPinViaBiometric) {
      final validPin = await auth.verifyPin(pin);
      if (!validPin) {
        state = AuthState(
          isLoading: false,
          biometricLockEnabled: lockEnabled,
          errorMessage: 'Incorrect PIN. Default demo PIN is 1234.',
        );
        return false;
      }
    }

    await ref.read(storageRepositoryProvider).initialize();
    final user = await auth.loginWithRole(
      role: role,
      name: name,
      department: department,
    );
    state = AuthState(
      user: user,
      biometricLockEnabled: lockEnabled,
      isAppLocked: false,
    );
    return true;
  }

  Future<BiometricAuthOutcome> unlockWithBiometric(String reason) async {
    state = state.copyWith(isPromptingBiometric: true);
    final outcome = await ref
        .read(authSecurityServiceProvider)
        .authenticateBiometricDetailed(reason);
    state = state.copyWith(
      isPromptingBiometric: false,
      isAppLocked: outcome.isSuccess ? false : state.isAppLocked,
    );
    return outcome;
  }

  Future<bool> unlockWithPin(String pin) async {
    final ok = await ref.read(authSecurityServiceProvider).verifyPin(pin);
    if (ok) {
      state = state.copyWith(isAppLocked: false);
    }
    return ok;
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
// Workspace Data & Active Scanning Session State
// ---------------------------------------------------------------------------

class ScanWorkspaceState {
  final bool isLoading;
  final List<InstitutionConfig> institutions;
  final InstitutionConfig? activeInstitution;
  final List<Subject> subjects;
  final List<Exam> exams;
  final List<Student> students;
  final List<ScanSession> sessions;
  final ScanSession? activeSession;
  final List<ScanResult> activeSessionResults;
  final List<AreaTemplate> areaTemplates;
  final List<TableTemplate> tableTemplates;
  final List<AuditEntry> auditEntries;
  final List<RevaluationRecord> revaluations;
  final GraceRule graceRule;
  final List<AppNotification> notifications;
  final int pendingSyncCount;
  final NormalizedRect selectedArea;
  final DetectedTableGrid activeTableGrid;
  final ExcelWorkbookPreview? excelPreview;
  final GoogleExcelAccountConfig? googleExcelConfig;
  final SheetAccessPolicy? activeSheetPolicy;
  final String? statusBanner;

  const ScanWorkspaceState({
    this.isLoading = true,
    this.institutions = const [],
    this.activeInstitution,
    this.subjects = const [],
    this.exams = const [],
    this.students = const [],
    this.sessions = const [],
    this.activeSession,
    this.activeSessionResults = const [],
    this.areaTemplates = const [],
    this.tableTemplates = const [],
    this.auditEntries = const [],
    this.revaluations = const [],
    this.graceRule = const GraceRule(id: 'GR-DEFAULT', name: 'Default Rule'),
    this.notifications = const [],
    this.pendingSyncCount = 0,
    this.selectedArea = NormalizedRect.defaultBookletBox,
    this.activeTableGrid = const DetectedTableGrid(
      rowDividers: [0.08, 0.25, 0.42, 0.59, 0.76, 0.92],
      colDividers: [0.06, 0.34, 0.72, 0.94],
      cells: [],
      cellConfidences: [],
    ),
    this.excelPreview,
    this.googleExcelConfig,
    this.activeSheetPolicy,
    this.statusBanner,
  });

  bool canEditFor(User? user) => activeSheetPolicy?.canEdit(user) ?? true;

  ScanWorkspaceState copyWith({
    bool? isLoading,
    List<InstitutionConfig>? institutions,
    InstitutionConfig? activeInstitution,
    List<Subject>? subjects,
    List<Exam>? exams,
    List<Student>? students,
    List<ScanSession>? sessions,
    ScanSession? activeSession,
    List<ScanResult>? activeSessionResults,
    List<AreaTemplate>? areaTemplates,
    List<TableTemplate>? tableTemplates,
    List<AuditEntry>? auditEntries,
    List<RevaluationRecord>? revaluations,
    GraceRule? graceRule,
    List<AppNotification>? notifications,
    int? pendingSyncCount,
    NormalizedRect? selectedArea,
    DetectedTableGrid? activeTableGrid,
    ExcelWorkbookPreview? excelPreview,
    GoogleExcelAccountConfig? googleExcelConfig,
    bool clearGoogleExcelConfig = false,
    SheetAccessPolicy? activeSheetPolicy,
    String? statusBanner,
  }) {
    return ScanWorkspaceState(
      isLoading: isLoading ?? this.isLoading,
      institutions: institutions ?? this.institutions,
      activeInstitution: activeInstitution ?? this.activeInstitution,
      subjects: subjects ?? this.subjects,
      exams: exams ?? this.exams,
      students: students ?? this.students,
      sessions: sessions ?? this.sessions,
      activeSession: activeSession ?? this.activeSession,
      activeSessionResults: activeSessionResults ?? this.activeSessionResults,
      areaTemplates: areaTemplates ?? this.areaTemplates,
      tableTemplates: tableTemplates ?? this.tableTemplates,
      auditEntries: auditEntries ?? this.auditEntries,
      revaluations: revaluations ?? this.revaluations,
      graceRule: graceRule ?? this.graceRule,
      notifications: notifications ?? this.notifications,
      pendingSyncCount: pendingSyncCount ?? this.pendingSyncCount,
      selectedArea: selectedArea ?? this.selectedArea,
      activeTableGrid: activeTableGrid ?? this.activeTableGrid,
      excelPreview: excelPreview ?? this.excelPreview,
      googleExcelConfig: clearGoogleExcelConfig
          ? null
          : (googleExcelConfig ?? this.googleExcelConfig),
      activeSheetPolicy: activeSheetPolicy ?? this.activeSheetPolicy,
      statusBanner: statusBanner,
    );
  }
}

class WorkspaceNotifier extends Notifier<ScanWorkspaceState> {
  final _uuid = const Uuid();

  @override
  ScanWorkspaceState build() {
    return ScanWorkspaceState(
      activeTableGrid: TableDetectorService.defaultSampleGrid(),
    );
  }

  Future<void> loadAll() async {
    state = state.copyWith(isLoading: true);
    final storage = ref.read(storageRepositoryProvider);
    await storage.initialize();

    final subjects = await storage.getSubjects();
    final exams = await storage.getExams();
    final students = await storage.getStudents();
    final sessions = await storage.getSessions();
    final institutions = await storage.getInstitutions();
    final activeInstitution = await storage.getActiveInstitution();
    final areaTemplates = await storage.getAreaTemplates();
    final tableTemplates = await storage.getTableTemplates();
    final audits = await storage.getAuditEntries();
    final revals = await storage.getRevaluationRecords();
    final grace = await storage.getGraceRule();
    final notifications = await storage.getNotifications();
    final pendingSync = await storage.getPendingSyncItems();

    final previousActiveId = state.activeSession?.id;
    var active = previousActiveId != null
        ? sessions.firstWhere(
            (s) => s.id == previousActiveId,
            orElse: () => state.activeSession!,
          )
        : (sessions.isNotEmpty ? sessions.first : null);
    final excelSvc = ref.read(excelServiceProvider);

    // Ensure sample workbook exists on disk so Booklet/Table saves work out of the box
    String sampleExcelPath;
    try {
      sampleExcelPath = await excelSvc.createSampleCollegeWorkbook(
        students: students,
      );
      if (active != null &&
          !active.excelFilePath.contains('/') &&
          !active.excelFilePath.contains('\\')) {
        active = active.copyWith(excelFilePath: sampleExcelPath);
        await storage.saveSession(active);
      }
    } catch (_) {
      sampleExcelPath = active?.excelFilePath ?? 'Sample_Mark_Sheet.xlsx';
    }

    final existingPreviewPath = state.excelPreview?.filePath;
    String targetWorkbookPath = sampleExcelPath;
    String? preferredSheet;
    if (existingPreviewPath != null &&
        await File(existingPreviewPath).exists()) {
      targetWorkbookPath = existingPreviewPath;
      preferredSheet = state.excelPreview?.activeSheet;
    } else if (active != null && await File(active.excelFilePath).exists()) {
      targetWorkbookPath = active.excelFilePath;
      preferredSheet = active.sheetName;
    }

    ExcelWorkbookPreview? preview;
    try {
      preview = await excelSvc.inspectWorkbook(
        targetWorkbookPath,
        preferredSheet: preferredSheet,
      );
    } catch (_) {
      try {
        preview = await excelSvc.inspectWorkbook(sampleExcelPath);
      } catch (_) {
        preview = null;
      }
    }

    final results = active == null
        ? <ScanResult>[]
        : await storage.getResultsForSession(active.id);
    final googleCfg = await ref.read(googleSheetsServiceProvider).loadSavedConfig();
    final activePath = preview?.filePath ?? active?.excelFilePath ?? sampleExcelPath;
    final policy = await _resolvePolicyFor(
      excelFilePath: activePath,
      sheetLabel: preview?.fileName ?? activePath,
      googleCfg: googleCfg,
    );

    state = state.copyWith(
      isLoading: false,
      institutions: institutions,
      activeInstitution: activeInstitution,
      subjects: subjects,
      exams: exams,
      students: students,
      sessions: sessions,
      activeSession: active,
      activeSessionResults: results,
      areaTemplates: areaTemplates,
      tableTemplates: tableTemplates,
      auditEntries: audits,
      revaluations: revals,
      graceRule: grace,
      notifications: notifications,
      pendingSyncCount: pendingSync.length,
      excelPreview: preview,
      googleExcelConfig: googleCfg,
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
    final results = await storage.getResultsForSession(session.id);
    ExcelWorkbookPreview? preview = state.excelPreview;
    try {
      preview = await ref.read(excelServiceProvider).inspectWorkbook(
            session.excelFilePath,
            preferredSheet: session.sheetName,
          );
    } catch (_) {}

    final policy = await _resolvePolicyFor(
      excelFilePath: session.excelFilePath,
      sheetLabel: preview?.fileName ?? session.excelFilePath,
      googleCfg: state.googleExcelConfig,
    );

    state = state.copyWith(
      activeSession: session,
      activeSessionResults: results,
      excelPreview: preview,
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
    await loadAll();
    state = state.copyWith(
      activeSession: updated,
      selectedArea: mode == ScanMode.table
          ? NormalizedRect.defaultTableBox
          : NormalizedRect.defaultBookletBox,
    );
  }

  Future<ScanSession> createOrActivateSession({
    required Subject subject,
    required Exam exam,
    required String excelFilePath,
    required String sheetName,
    required String targetColumn,
    required ColumnValueType valueType,
    required ScanMode mode,
    bool isDualEntrySecondPass = false,
  }) async {
    final user = ref.read(authProvider).user;
    final now = DateTime.now();
    final matchedPreviewCount =
        (state.excelPreview?.filePath == excelFilePath &&
                state.excelPreview!.registerToRowIndex.isNotEmpty)
            ? state.excelPreview!.registerToRowIndex.length
            : state.students.length;
    final session = ScanSession(
      id: 'SES-${_uuid.v4().substring(0, 8).toUpperCase()}',
      title: '${subject.code} • ${exam.name}',
      subjectId: subject.id,
      subjectName: subject.name,
      examId: exam.id,
      examName: exam.name,
      excelFilePath: excelFilePath,
      sheetName: sheetName,
      targetColumn: targetColumn,
      valueType: valueType,
      mode: mode,
      totalExpected: matchedPreviewCount,
      scannedCount: 0,
      staffId: user?.id ?? 'USR-STAFF-01',
      staffName: user?.name ?? 'Staff User',
      isDualEntrySecondPass: isDualEntrySecondPass,
      isSynced: false,
      createdAt: now,
      updatedAt: now,
    );
    await ref.read(storageRepositoryProvider).saveSession(session);
    state = state.copyWith(activeSession: session);
    await loadAll();
    await selectSession(session);
    return session;
  }

  Future<void> _syncStudentsFromWorkbook(
    String filePath, {
    String? preferredSheet,
  }) async {
    try {
      final user = ref.read(authProvider).user;
      final extracted =
          await ref.read(excelServiceProvider).extractStudentsFromWorkbook(
                filePath,
                preferredSheet: preferredSheet,
                department: user?.department ?? 'Computer Science',
              );
      if (extracted.isNotEmpty) {
        await ref.read(storageRepositoryProvider).upsertStudents(extracted);
        final allStudents =
            await ref.read(storageRepositoryProvider).getStudents();
        state = state.copyWith(students: allStudents);
      }
    } catch (_) {}
  }

  Future<int> importStudentsFromFile(
    String? filePath, {
    Uint8List? bytes,
    String? fileName,
  }) async {
    final user = ref.read(authProvider).user;
    final dept = user?.department ?? 'Computer Science';
    final excelSvc = ref.read(excelServiceProvider);
    final resolvedName = (fileName ?? filePath ?? '').toLowerCase();
    final List<Student> imported;
    if (resolvedName.endsWith('.csv')) {
      final Uint8List rawBytes;
      if (bytes != null && bytes.isNotEmpty) {
        rawBytes = bytes;
      } else if (filePath != null && filePath.isNotEmpty) {
        rawBytes = await File(filePath).readAsBytes();
      } else {
        return 0;
      }
      final raw = utf8.decode(rawBytes, allowMalformed: true);
      imported = excelSvc.extractStudentsFromCsv(raw, department: dept);
    } else if (bytes != null && bytes.isNotEmpty) {
      imported = excelSvc.extractStudentsFromBytes(
        bytes: bytes,
        department: dept,
      );
    } else if (filePath != null && filePath.isNotEmpty) {
      imported = await excelSvc.extractStudentsFromWorkbook(
        filePath,
        department: dept,
      );
    } else {
      return 0;
    }
    if (imported.isEmpty) return 0;
    await ref.read(storageRepositoryProvider).upsertStudents(imported);
    await loadAll();
    return imported.length;
  }

  Future<ExcelWorkbookPreview> loadWorkbookFromPath(
    String filePath, {
    String? preferredSheet,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    final preview = await excelSvc.inspectWorkbook(
      filePath,
      preferredSheet: preferredSheet,
    );
    await _syncStudentsFromWorkbook(
      filePath,
      preferredSheet: preview.activeSheet,
    );
    final policy = await _resolvePolicyFor(
      excelFilePath: filePath,
      sheetLabel: preview.fileName,
      googleCfg: state.googleExcelConfig,
    );
    state = state.copyWith(excelPreview: preview, activeSheetPolicy: policy);
    return preview;
  }

  /// Persists a user-picked `.xlsx` or `.csv` file into app storage, loads its
  /// sheets/headers/students, and optionally binds it to the active session.
  Future<ExcelWorkbookPreview> uploadWorkbookFromPickedFile({
    String? sourcePath,
    Uint8List? bytes,
    required String originalFileName,
    bool activateOnCurrentSession = false,
  }) async {
    final excelSvc = ref.read(excelServiceProvider);
    final persistedPath = await excelSvc.persistUploadedWorkbook(
      sourcePath: sourcePath,
      bytes: bytes,
      originalFileName: originalFileName,
    );
    await disconnectGoogleSheet();
    final preview = await loadWorkbookFromPath(persistedPath);
    if (activateOnCurrentSession && state.activeSession != null) {
      final updated = state.activeSession!.copyWith(
        excelFilePath: persistedPath,
        sheetName: preview.activeSheet,
        targetColumn:
            preview.suggestedMarkColumnLetter ?? state.activeSession!.targetColumn,
        totalExpected: preview.registerToRowIndex.isNotEmpty
            ? preview.registerToRowIndex.length
            : state.students.length,
        updatedAt: DateTime.now(),
      );
      await ref.read(storageRepositoryProvider).saveSession(updated);
      state = state.copyWith(activeSession: updated);
      await loadAll();
    }
    return preview;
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
    await _syncStudentsFromWorkbook(
      outcome.config.localMirrorPath,
      preferredSheet: outcome.preview.activeSheet,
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
              students: state.students,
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

  Future<void> updateActiveSheetAccessMode({
    required SheetAccessMode mode,
    List<String>? allowedEditorEmails,
  }) async {
    final currentPolicy = state.activeSheetPolicy;
    if (currentPolicy == null) return;
    final user = ref.read(authProvider).user;
    final updated = await ref.read(sheetAccessServiceProvider).updateAccessMode(
          current: currentPolicy,
          newMode: mode,
          actor: user,
          allowedEditorEmails: allowedEditorEmails,
        );
    await ref.read(storageRepositoryProvider).addAuditEntry(
          AuditEntry(
            id: 'AUD-${_uuid.v4().substring(0, 8)}',
            sessionId: state.activeSession?.id ?? 'SHEET-ACCESS',
            registerNumber: currentPolicy.sheetLabel,
            subjectCode: state.activeSession?.subjectId ?? 'WORKBOOK',
            fieldName: 'Sheet Access',
            oldValue: currentPolicy.accessMode.label,
            newValue: updated.accessMode.label,
            changedByUserId: user?.id ?? 'USR-OWNER',
            changedByUserName: user?.name ?? 'Owner',
            changedByRole: user?.role.displayName ?? 'Staff',
            reason: 'Updated workbook access level',
            timestamp: DateTime.now(),
          ),
        );
    state = state.copyWith(activeSheetPolicy: updated);
    await loadAll();
  }

  Future<void> transferActiveSheetOwnership({
    required String newOwnerName,
    required String newOwnerEmail,
    required Role newOwnerRole,
  }) async {
    final currentPolicy = state.activeSheetPolicy;
    if (currentPolicy == null) return;
    final user = ref.read(authProvider).user;
    final updated =
        await ref.read(sheetAccessServiceProvider).transferOwnership(
              current: currentPolicy,
              actor: user,
              newOwnerName: newOwnerName,
              newOwnerEmail: newOwnerEmail,
              newOwnerRole: newOwnerRole,
            );
    await ref.read(storageRepositoryProvider).addAuditEntry(
          AuditEntry(
            id: 'AUD-${_uuid.v4().substring(0, 8)}',
            sessionId: state.activeSession?.id ?? 'SHEET-OWNER',
            registerNumber: currentPolicy.sheetLabel,
            subjectCode: state.activeSession?.subjectId ?? 'WORKBOOK',
            fieldName: 'Sheet Ownership',
            oldValue: '${currentPolicy.ownerName} (${currentPolicy.ownerEmail})',
            newValue: '${updated.ownerName} (${updated.ownerEmail})',
            changedByUserId: user?.id ?? 'USR-OWNER',
            changedByUserName: user?.name ?? 'Owner',
            changedByRole: user?.role.displayName ?? 'Staff',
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
    required String subjectCode,
    required String targetColumn,
    required ColumnValueType valueType,
    double maxMarks = 100,
  }) async {
    final tpl = AreaTemplate(
      id: 'TPL-${_uuid.v4().substring(0, 6).toUpperCase()}',
      name: name,
      subjectCode: subjectCode,
      targetColumn: targetColumn,
      valueType: valueType,
      area: state.selectedArea,
      maxMarks: maxMarks,
      createdAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveAreaTemplate(tpl);
    await loadAll();
  }

  /// Persists a confirmed scan result into SQLite, writes into the Excel sheet,
  /// saves encrypted proof image, records audit log & handwriting correction,
  /// checks dual-entry & notifies HOD when batch completes.
  Future<ScanResult> confirmAndSaveScanResult({
    required String registerNumber,
    required String rawOcrText,
    required String confirmedValue,
    required MarkSpecialStatus specialStatus,
    required List<DigitConfidence> digitConfidences,
    required double overallConfidence,
    required Uint8List? croppedProofBytes,
    String? bookletBarcode,
    List<double> questionWiseMarks = const [],
    double? questionSum,
  }) async {
    final storage = ref.read(storageRepositoryProvider);
    final excelSvc = ref.read(excelServiceProvider);
    final imgSvc = ref.read(imageProcessingServiceProvider);
    final syncRepo = ref.read(syncBackupRepositoryProvider);
    final validation = ref.read(validationEngineProvider);
    final session = state.activeSession;
    if (session == null) {
      throw StateError('No active scan session. Please select or set up a sheet first.');
    }
    final user = ref.read(authProvider).user;
    final policy = state.activeSheetPolicy;
    if (policy != null && !policy.canEdit(user)) {
      throw StateError(policy.editDeniedReason(user));
    }

    final student = await storage.findStudentByRegisterNumber(registerNumber);
    final studentName = student?.name ?? 'Student $registerNumber';

    var proofPath = '';
    if (croppedProofBytes != null && croppedProofBytes.isNotEmpty) {
      try {
        proofPath = await imgSvc.saveProofImage(
          croppedBytes: croppedProofBytes,
          sessionId: session.id,
          registerNumber: registerNumber,
          encryptProof: true,
        );
      } catch (_) {
        proofPath = '';
      }
    }

    int? writtenRow = student?.excelRowIndex;
    final matchedRegCol = (state.excelPreview?.filePath == session.excelFilePath)
        ? state.excelPreview?.registerColumnLetter
        : null;
    try {
      writtenRow = await excelSvc.writeCellByRegisterNumber(
        filePath: session.excelFilePath,
        sheetName: session.sheetName,
        registerNumber: registerNumber,
        targetColumnLetter: session.targetColumn,
        value: confirmedValue,
        valueType: session.valueType,
        registerColumnLetter: matchedRegCol,
        fallbackRowIndex: student?.excelRowIndex,
      );
    } catch (_) {
      if (await File(session.excelFilePath).exists()) {
        rethrow;
      }
      // Keep SQLite source-of-truth intact if no local workbook is mounted
    }

    // Best-effort live push to linked Google Sheet if credentials/webhook exist
    final googleCfg = state.googleExcelConfig;
    if (googleCfg != null &&
        session.excelFilePath == googleCfg.localMirrorPath &&
        googleCfg.supportsLiveWriteBack) {
      try {
        await ref.read(googleSheetsServiceProvider).pushCellUpdateToGoogleSheet(
              config: googleCfg,
              registerNumber: registerNumber,
              studentName: studentName,
              targetColumnLetter: session.targetColumn,
              value: confirmedValue,
              excelRowIndex: writtenRow,
            );
      } catch (_) {}
    }

    final totalMismatch = validation.hasAutoTotalMismatch(
      questionWiseMarks: questionWiseMarks,
      writtenTotal: double.tryParse(confirmedValue),
    );

    // Check if another session for same subject has a first-pass value (Dual Entry)
    var dualMismatch = false;
    String? otherVal;
    for (final s in state.sessions) {
      if (s.id != session.id && s.subjectId == session.subjectId) {
        final otherResults = await storage.getResultsForSession(s.id);
        final match = otherResults.where(
          (r) => r.registerNumber.toUpperCase() == registerNumber.toUpperCase(),
        );
        if (match.isNotEmpty &&
            match.first.confirmedValue != confirmedValue) {
          dualMismatch = true;
          otherVal = match.first.confirmedValue;
        }
      }
    }

    final result = ScanResult(
      id: 'RES-${_uuid.v4().substring(0, 8).toUpperCase()}',
      sessionId: session.id,
      registerNumber: registerNumber.toUpperCase(),
      studentName: studentName,
      bookletBarcode: bookletBarcode,
      rawOcrText: rawOcrText,
      confirmedValue: confirmedValue,
      valueType: session.valueType,
      specialStatus: specialStatus,
      digitConfidences: digitConfidences,
      overallConfidence: overallConfidence,
      croppedImagePath: proofPath,
      excelRowIndex: writtenRow,
      targetColumn: session.targetColumn,
      questionWiseMarks: questionWiseMarks,
      questionSum: questionSum,
      hasTotalMismatch: totalMismatch,
      hasDualEntryMismatch: dualMismatch,
      dualEntryOtherValue: otherVal,
      isEncryptedProof: true,
      scannedAt: DateTime.now(),
    );

    await storage.saveScanResult(result);

    // Learn staff handwriting correction if edited from raw OCR
    if (rawOcrText.trim().isNotEmpty && rawOcrText.trim() != confirmedValue.trim()) {
      await storage.recordHandwritingCorrection(
        staffId: user?.id ?? session.staffId,
        rawOcr: rawOcrText.trim(),
        correctedValue: confirmedValue.trim(),
      );
      await storage.addAuditEntry(
        AuditEntry(
          id: 'AUD-${_uuid.v4().substring(0, 8)}',
          sessionId: session.id,
          registerNumber: registerNumber.toUpperCase(),
          subjectCode: session.subjectId,
          fieldName: 'Col ${session.targetColumn}',
          oldValue: rawOcrText.trim(),
          newValue: confirmedValue.trim(),
          changedByUserId: user?.id ?? session.staffId,
          changedByUserName: user?.name ?? session.staffName,
          changedByRole: user?.role.displayName ?? 'Staff',
          reason: 'Verified & corrected during OCR review',
          timestamp: DateTime.now(),
        ),
      );
    }

    final updatedResults = await storage.getResultsForSession(session.id);
    final updatedSession = session.copyWith(
      scannedCount: updatedResults.length,
      isSynced: false,
      updatedAt: DateTime.now(),
    );
    await storage.saveSession(updatedSession);
    await syncRepo.queueForSync(payloadType: 'result', referenceId: result.id);

    // Notify HOD if session reached 100% completion
    if (updatedResults.length >= updatedSession.totalExpected &&
        updatedSession.totalExpected > 0) {
      await storage.addNotification(
        AppNotification(
          id: 'NTF-${_uuid.v4().substring(0, 6)}',
          title: '${updatedSession.subjectName} Entry Complete',
          body:
              'All ${updatedResults.length} booklets scanned & saved to Excel by ${updatedSession.staffName}. Ready for HOD approval.',
          targetRole: 'HOD',
          createdAt: DateTime.now(),
        ),
      );
    }

    await loadAll();
    return result;
  }

  Future<void> deleteResultAndUndo(ScanResult result) async {
    final user = ref.read(authProvider).user;
    final policy = state.activeSheetPolicy;
    if (policy != null && !policy.canEdit(user)) {
      throw StateError(policy.editDeniedReason(user));
    }
    await ref.read(storageRepositoryProvider).deleteScanResult(result.id);
    await ref.read(excelServiceProvider).undoLastWrite();
    final session = state.activeSession;
    if (session != null) {
      final remaining =
          await ref.read(storageRepositoryProvider).getResultsForSession(session.id);
      await ref.read(storageRepositoryProvider).saveSession(
            session.copyWith(
              scannedCount: remaining.length,
              updatedAt: DateTime.now(),
            ),
          );
    }
    await loadAll();
  }

  void updateTableGrid(DetectedTableGrid grid) {
    state = state.copyWith(activeTableGrid: grid);
  }

  Future<int> saveTableGridToExcel({
    required DetectedTableGrid grid,
    required Map<int, ColumnRule> columnMapping,
    required int registerColIndex,
  }) async {
    final session = state.activeSession;
    if (session == null) return 0;
    final user = ref.read(authProvider).user;
    final policy = state.activeSheetPolicy;
    if (policy != null && !policy.canEdit(user)) {
      throw StateError(policy.editDeniedReason(user));
    }

    final excelSvc = ref.read(excelServiceProvider);
    final storage = ref.read(storageRepositoryProvider);

    var written = 0;
    final matchedRegCol = (state.excelPreview?.filePath == session.excelFilePath)
        ? state.excelPreview?.registerColumnLetter
        : null;
    try {
      written = await excelSvc.writeTableRows(
        filePath: session.excelFilePath,
        sheetName: session.sheetName,
        tableRows: grid.cells,
        columnMapping: columnMapping,
        registerSourceColumnIndex: registerColIndex,
        registerExcelColumnLetter: matchedRegCol,
      );
    } catch (_) {
      if (await File(session.excelFilePath).exists()) {
        rethrow;
      }
      written = grid.cells
          .where((r) => r.any((c) => c.trim().isNotEmpty))
          .length;
    }

    // Also persist each non-empty row into SQLite so Files search & Analytics reflect immediately
    final markEntry = columnMapping.entries.where(
      (e) => e.value.valueType == ColumnValueType.number,
    );
    final nameEntry = columnMapping.entries.where(
      (e) => e.value.valueType == ColumnValueType.text,
    );
    final markColIdx = markEntry.isNotEmpty
        ? markEntry.first.key
        : (grid.colCount > 1 ? grid.colCount - 1 : 0);
    final nameColIdx = nameEntry.isNotEmpty ? nameEntry.first.key : null;

    for (var i = 0; i < grid.cells.length; i++) {
      final row = grid.cells[i];
      if (row.isEmpty || row.every((c) => c.trim().isEmpty)) continue;
      final reg = registerColIndex < row.length && row[registerColIndex].trim().isNotEmpty
          ? row[registerColIndex].trim()
          : 'ROW-${i + 1}';
      final student = await storage.findStudentByRegisterNumber(reg);
      final val = markColIdx < row.length ? row[markColIdx].trim() : '';
      final parsedName = (nameColIdx != null &&
              nameColIdx < row.length &&
              row[nameColIdx].trim().isNotEmpty)
          ? row[nameColIdx].trim()
          : null;
      final conf = (i < grid.cellConfidences.length &&
              markColIdx < grid.cellConfidences[i].length)
          ? grid.cellConfidences[i][markColIdx]
          : 0.9;

      await storage.saveScanResult(
        ScanResult(
          id: 'TBL-${_uuid.v4().substring(0, 8)}',
          sessionId: session.id,
          registerNumber: reg.toUpperCase(),
          studentName: student?.name ?? parsedName ?? 'Student $reg',
          rawOcrText: val,
          confirmedValue: val,
          valueType: session.valueType,
          specialStatus: val.toUpperCase() == 'AB'
              ? MarkSpecialStatus.absent
              : MarkSpecialStatus.normal,
          digitConfidences: val
              .split('')
              .map((c) => DigitConfidence(character: c, confidence: conf))
              .toList(),
          overallConfidence: conf,
          croppedImagePath: '',
          excelRowIndex: student?.excelRowIndex ?? (i + 1),
          targetColumn: session.targetColumn,
          scannedAt: DateTime.now(),
        ),
      );
    }

    final updatedResults = await storage.getResultsForSession(session.id);
    await storage.saveSession(
      session.copyWith(
        scannedCount: updatedResults.length,
        isSynced: false,
        updatedAt: DateTime.now(),
      ),
    );

    await loadAll();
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
        sheetName: session?.sheetName ?? 'Marks',
        registerNoColumn: 'A',
        studentNameColumn: 'B',
        detectedColumnToExcel: mapping,
      ),
      createdAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveTableTemplate(tpl);
    await loadAll();
  }

  Future<void> updateGraceRule(GraceRule rule) async {
    await ref.read(storageRepositoryProvider).saveGraceRule(rule);
    await loadAll();
  }

  Future<void> addRevaluation({
    required String registerNumber,
    required String studentName,
    required String subjectCode,
    required String subjectName,
    required double oldMark,
    required double newMark,
    required String reason,
  }) async {
    final user = ref.read(authProvider).user;
    final record = RevaluationRecord(
      id: 'REV-${_uuid.v4().substring(0, 6)}',
      registerNumber: registerNumber,
      studentName: studentName,
      subjectCode: subjectCode,
      subjectName: subjectName,
      oldMark: oldMark,
      newMark: newMark,
      reason: reason,
      reviewedBy: user?.name ?? 'HOD',
      reviewedAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveRevaluationRecord(record);
    await ref.read(storageRepositoryProvider).addAuditEntry(
          AuditEntry(
            id: 'AUD-${_uuid.v4().substring(0, 8)}',
            sessionId: state.activeSession?.id ?? 'REVAL',
            registerNumber: registerNumber,
            subjectCode: subjectCode,
            fieldName: 'Revaluation Mark',
            oldValue: oldMark.toStringAsFixed(0),
            newValue: newMark.toStringAsFixed(0),
            changedByUserId: user?.id ?? 'USR-HOD-01',
            changedByUserName: user?.name ?? 'HOD',
            changedByRole: user?.role.displayName ?? 'HOD',
            reason: reason,
            timestamp: DateTime.now(),
          ),
        );
    await loadAll();
  }

  Future<SyncSummary> runCloudSync(CloudProviderType provider) async {
    final summary =
        await ref.read(syncBackupRepositoryProvider).runEncryptedBackupAndSync(provider);
    await loadAll();
    return summary;
  }

  Future<void> notifyHodNow() async {
    final session = state.activeSession;
    await ref.read(storageRepositoryProvider).addNotification(
          AppNotification(
            id: 'NTF-${_uuid.v4().substring(0, 6)}',
            title: 'Result Sheet Shared with HOD',
            body:
                '${session?.title ?? 'Subject Marks'} (${state.activeSessionResults.length} entries) sent for HOD review.',
            targetRole: 'HOD',
            createdAt: DateTime.now(),
          ),
        );
    await loadAll();
  }

  Future<void> switchInstitution(String institutionId) async {
    await ref
        .read(multiInstitutionAdapterProvider)
        .switchInstitution(institutionId);
    final active = await ref.read(storageRepositoryProvider).getActiveInstitution();
    if (active != null) {
      ref.read(appSettingsProvider.notifier).updateInstitution(
            name: active.name,
            code: active.code,
            address: active.address,
          );
    }
    await loadAll();
  }

  Future<void> saveInstitutionProfile({
    String? existingId,
    required String name,
    required String code,
    required String address,
    String department = 'Computer Science',
    double defaultPassMark = 40.0,
    bool setActive = true,
  }) async {
    final inst = InstitutionConfig(
      id: existingId ?? 'INST-${_uuid.v4().substring(0, 5).toUpperCase()}',
      name: name.trim(),
      code: code.trim().toUpperCase(),
      address: address.trim(),
      department: department.trim().isEmpty ? 'Computer Science' : department.trim(),
      defaultPassMark: defaultPassMark,
    );
    await ref
        .read(storageRepositoryProvider)
        .saveInstitution(inst, setActive: setActive);
    if (setActive) {
      ref.read(appSettingsProvider.notifier).updateInstitution(
            name: inst.name,
            code: inst.code,
            address: inst.address,
          );
    }
    await loadAll();
  }

  Future<void> saveCustomAreaTemplate({
    required String name,
    required String subjectCode,
    required String targetColumn,
    required ColumnValueType valueType,
    required NormalizedRect area,
    double maxMarks = 100,
    bool applyImmediately = true,
  }) async {
    final tpl = AreaTemplate(
      id: 'TPL-${_uuid.v4().substring(0, 6).toUpperCase()}',
      name: name.trim(),
      subjectCode: subjectCode.trim().toUpperCase(),
      targetColumn: targetColumn.trim().toUpperCase(),
      valueType: valueType,
      area: area,
      maxMarks: maxMarks,
      createdAt: DateTime.now(),
    );
    await ref.read(storageRepositoryProvider).saveAreaTemplate(tpl);
    if (applyImmediately) {
      state = state.copyWith(selectedArea: area);
    }
    await loadAll();
  }

  void applyAreaTemplate(AreaTemplate template) {
    state = state.copyWith(selectedArea: template.area);
  }
}

final workspaceProvider =
    NotifierProvider<WorkspaceNotifier, ScanWorkspaceState>(
  WorkspaceNotifier.new,
);
