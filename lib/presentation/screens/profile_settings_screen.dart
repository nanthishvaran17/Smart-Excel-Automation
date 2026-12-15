import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/auth_security_service.dart';
import '../../data/services/pdf_report_service.dart';
import '../../domain/entities/document_packs.dart';
import '../../domain/entities/reports.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/ai_vision_setup_sheet.dart';
import '../widgets/excel_power_sheets.dart';
import '../widgets/google_drive_picker_sheet.dart';
import '../widgets/sheet_access_dialog.dart';
import 'login_screen.dart';

class ProfileSettingsScreen extends ConsumerStatefulWidget {
  const ProfileSettingsScreen({super.key});

  @override
  ConsumerState<ProfileSettingsScreen> createState() =>
      _ProfileSettingsScreenState();
}

class _ProfileSettingsScreenState
    extends ConsumerState<ProfileSettingsScreen> {
  bool _hasAiKey = false;
  BiometricCapability? _bioCap;
  bool _hasPin = false;

  @override
  void initState() {
    super.initState();
    _refreshStatusCaches();
  }

  Future<void> _refreshStatusCaches() async {
    final aiFuture =
        ref.read(aiVisionOcrServiceProvider).hasConfiguredApiKey();
    final bioFuture =
        ref.read(authSecurityServiceProvider).getBiometricCapability();
    final pinFuture = ref.read(authSecurityServiceProvider).hasPinConfigured();
    final results = await Future.wait<dynamic>([aiFuture, bioFuture, pinFuture]);
    if (!mounted) return;
    setState(() {
      _hasAiKey = results[0] as bool;
      _bioCap = results[1] as BiometricCapability;
      _hasPin = results[2] as bool;
    });
  }

  Widget _tileDivider(ColorScheme scheme) => Divider(
        height: 1,
        thickness: 0.6,
        indent: 60,
        endIndent: 14,
        color: scheme.outlineVariant.withValues(alpha: 0.55),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final auth = ref.watch(authProvider);
    final locale = ref.watch(localeProvider);
    final themeMode = ref.watch(themeModeProvider);
    final palette = ref.watch(colorPaletteProvider);
    final customColors = ref.watch(customThemeColorsProvider);
    final settings = ref.watch(appSettingsProvider);
    final ws = ref.watch(workspaceProvider);
    final user = auth.user;
    final googleAcc = ws.googleAccount;
    final scheme = Theme.of(context).colorScheme;
    final displayName =
        (googleAcc?.displayName ?? user?.name ?? '').trim().isNotEmpty
            ? (googleAcc?.displayName ?? user?.name ?? '').trim()
            : 'Smart Excel User';
    final initialChar = displayName[0].toUpperCase();
    final displayEmail = googleAcc?.email ??
        (user?.email.isNotEmpty == true ? user!.email : 'Offline Mode');

    final modeLabel = switch (themeMode) {
      ThemeMode.light => l10n.t('theme_white'),
      ThemeMode.dark => l10n.t('theme_dark'),
      ThemeMode.system => l10n.t('theme_auto'),
    };
    final accentLabel = customColors != null ? 'Custom' : palette.label;
    final aiSubtitle = _hasAiKey && settings.useAiVisionOcr
        ? 'Active • Tamil, handwriting & smart columns'
        : _hasAiKey
            ? 'Paused • Using offline ML Kit only'
            : 'Add free Gemini key for Tamil & handwriting';

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('profile_title')),
        actions: [
          IconButton(
            tooltip: 'How to Use',
            onPressed: () => _showQuickGuideSheet(context),
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s32,
        ),
        children: [
          // 1. Clean Account & Sync Status Card
          SmartCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: scheme.primary.withValues(alpha: 0.14),
                      child: Text(
                        initialChar,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            displayEmail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: () => showGoogleDrivePickerSheet(context, ref),
                      child: Text(
                        googleAcc == null
                            ? 'Google'
                            : (googleAcc.hasDriveAccess ? 'Drive' : 'Grant'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        ws.pendingSyncCount == 0
                            ? Icons.cloud_done_outlined
                            : Icons.cloud_sync_outlined,
                        size: 16,
                        color: ws.pendingSyncCount == 0
                            ? AppTheme.accent
                            : AppTheme.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${ws.sessions.length} ${ws.sessions.length == 1 ? 'sheet' : 'sheets'} • '
                          '${ws.pendingSyncCount == 0 ? 'All synced' : '${ws.pendingSyncCount} pending sync'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                      if (ws.pendingSyncCount > 0)
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                          ),
                          onPressed: () => _syncProvider(
                            context,
                            ref,
                            CloudProviderType.googleDrive,
                          ),
                          child: const Text('Sync Now'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // 2. General
          _SettingsSectionHeader(title: l10n.t('general_section')),
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  leading: const _SettingsIconBadge(
                    icon: Icons.translate_rounded,
                    color: Color(0xFF2AABEE),
                  ),
                  title: Text(l10n.t('language')),
                  subtitle: Text(
                    AppLocalizations.languageDisplayNames[locale.languageCode] ??
                        'English',
                  ),
                  onTap: () => _showLanguagePickerSheet(context, ref),
                  trailing: const Icon(Icons.chevron_right_rounded),
                ),
                _tileDivider(scheme),
                ListTile(
                  leading: _SettingsIconBadge(
                    icon: Icons.palette_outlined,
                    color: customColors?.primary ?? palette.primary,
                  ),
                  title: Text(l10n.t('theme')),
                  subtitle: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: customColors?.primary ?? palette.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '$modeLabel • $accentLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TelegramDayNightSwitch(
                        isDark: themeMode == ThemeMode.dark ||
                            (themeMode == ThemeMode.system &&
                                MediaQuery.platformBrightnessOf(context) ==
                                    Brightness.dark),
                        accentColor: customColors?.primary ?? palette.primary,
                        onToggle: () {
                          HapticFeedback.selectionClick();
                          final currentlyDark = themeMode == ThemeMode.dark ||
                              (themeMode == ThemeMode.system &&
                                  MediaQuery.platformBrightnessOf(context) ==
                                      Brightness.dark);
                          ref
                              .read(themeModeProvider.notifier)
                              .setThemeMode(
                                currentlyDark
                                    ? ThemeMode.light
                                    : ThemeMode.dark,
                              );
                        },
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                  onTap: () => _showAppearanceSheet(context, ref),
                ),
                _tileDivider(scheme),
                SwitchListTile(
                  secondary: const _SettingsIconBadge(
                    icon: Icons.text_fields_rounded,
                    color: Color(0xFFF59E0B),
                  ),
                  title: Text(l10n.t('large_text')),
                  subtitle: const Text('15% bigger labels for easier reading'),
                  value: settings.largeFontAccessibility,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setLargeFontAccessibility(v),
                ),
                _tileDivider(scheme),
                ListTile(
                  leading: const _SettingsIconBadge(
                    icon: Icons.help_outline_rounded,
                    color: Color(0xFF10B981),
                  ),
                  title: const Text('How to Use (3 Easy Steps)'),
                  subtitle: const Text('Scan, select cells for SUM, and share'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showQuickGuideSheet(context),
                ),
              ],
            ),
          ),

          // 3. Scanner
          _SettingsSectionHeader(title: l10n.t('scanner_section')),
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const _SettingsIconBadge(
                    icon: Icons.flash_on_rounded,
                    color: Color(0xFF0C831F),
                  ),
                  title: Text(l10n.t('quick_save')),
                  subtitle: Text(l10n.t('quick_save_sub')),
                  value: settings.skipPopupQuickConvert,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setSkipPopupQuickConvert(v),
                ),
                _tileDivider(scheme),
                SwitchListTile(
                  secondary: const _SettingsIconBadge(
                    icon: Icons.center_focus_strong_rounded,
                    color: Color(0xFF0F766E),
                  ),
                  title: Text(l10n.t('auto_scan')),
                  subtitle: Text(l10n.t('auto_scan_sub')),
                  value: settings.autoCaptureDefault,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoCaptureDefault(v),
                ),
                _tileDivider(scheme),
                SwitchListTile(
                  secondary: const _SettingsIconBadge(
                    icon: Icons.auto_fix_high_rounded,
                    color: Color(0xFF6D28D9),
                  ),
                  title: Text(l10n.t('enhance_image')),
                  subtitle: Text(l10n.t('enhance_image_sub')),
                  value: settings.autoFixLowLight,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoFixLowLight(v),
                ),
                _tileDivider(scheme),
                SwitchListTile(
                  secondary: const _SettingsIconBadge(
                    icon: Icons.volume_up_rounded,
                    color: Color(0xFF0284C7),
                  ),
                  title: Text(l10n.t('voice_readback')),
                  subtitle: const Text('Speaks scanned values aloud to verify'),
                  value: settings.autoVoiceConfirm,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoVoiceConfirm(v),
                ),
                _tileDivider(scheme),
                ListTile(
                  leading: const _SettingsIconBadge(
                    icon: Icons.auto_awesome_rounded,
                    color: Color(0xFF0F766E),
                  ),
                  title: const Text('AI Handwriting & Tamil OCR'),
                  subtitle: Text(aiSubtitle),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    final updated = await showAiVisionSetupSheet(context, ref);
                    if (updated) {
                      await _refreshStatusCaches();
                    }
                  },
                ),
              ],
            ),
          ),

          // 4. Security & Data
          _SettingsSectionHeader(title: l10n.t('security_section')),
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: _SettingsIconBadge(
                    icon: Icons.fingerprint_rounded,
                    color: scheme.secondary,
                  ),
                  title: Text(l10n.t('app_lock')),
                  subtitle: Text(
                    _bioCap?.displayLabel ?? 'Fingerprint or PIN on open',
                  ),
                  value: auth.biometricLockEnabled,
                  onChanged: (enabled) async {
                    final sec = ref.read(authSecurityServiceProvider);
                    if (enabled) {
                      final hasCustomPin = await sec.hasPinConfigured();
                      if (!hasCustomPin) {
                        if (!context.mounted) return;
                        final pinCreated = await _showPinDialog(context, ref);
                        if (!pinCreated) return;
                        await _refreshStatusCaches();
                      }
                      if (!context.mounted) return;
                      final outcome = await ref
                          .read(authProvider.notifier)
                          .unlockWithBiometric(
                            'Confirm fingerprint to enable App Lock',
                          );
                      if (!context.mounted) return;
                      if (!outcome.isSuccess &&
                          outcome.status != BiometricAuthStatus.unavailable) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(outcome.message)),
                        );
                        return;
                      }
                    } else {
                      final verified =
                          await _verifyIdentityBeforeUnlockDisable(
                        context,
                        ref,
                      );
                      if (!verified) return;
                    }
                    await ref
                        .read(authProvider.notifier)
                        .setBiometricLockEnabled(enabled);
                  },
                ),
                _tileDivider(scheme),
                ListTile(
                  leading: const _SettingsIconBadge(
                    icon: Icons.lock_outline_rounded,
                    color: Color(0xFF475569),
                  ),
                  title: Text(l10n.t('change_pin')),
                  subtitle: Text(
                    _hasPin
                        ? 'Custom 4–6 digit PIN active'
                        : 'Not set yet — tap to create PIN',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    final changed = await _showPinDialog(context, ref);
                    if (changed) await _refreshStatusCaches();
                  },
                ),
                _tileDivider(scheme),
                ListTile(
                  leading: const _SettingsIconBadge(
                    icon: Icons.cloud_sync_outlined,
                    color: Color(0xFF0EA5E9),
                  ),
                  title: const Text('Backup & Restore'),
                  subtitle: Text(
                    ws.pendingSyncCount > 0
                        ? '${ws.pendingSyncCount} items ready for Drive backup'
                        : 'Google Drive sync & encrypted restore',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showBackupRestoreSheet(context, ref),
                ),
                _tileDivider(scheme),
                ListTile(
                  leading: const _SettingsIconBadge(
                    icon: Icons.bookmarks_outlined,
                    color: Color(0xFF4338CA),
                  ),
                  title: Text(l10n.t('saved_templates_title')),
                  subtitle: const Text('Reusable scan zones & table layouts'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${ws.areaTemplates.length + ws.tableTemplates.length}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                  onTap: () => _showTemplatesSheet(context, ref),
                ),
                _tileDivider(scheme),
                ListTile(
                  leading: const _SettingsIconBadge(
                    icon: Icons.tune_rounded,
                    color: Color(0xFF334155),
                  ),
                  title: Text(l10n.t('advanced')),
                  subtitle: Text(l10n.t('advanced_sub')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showAdvancedSheet(context, ref),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s24),

          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.danger,
              side: const BorderSide(color: AppTheme.danger),
            ),
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(l10n.t('logout')),
                  content: const Text(
                    'Sign out of this account? Your local workbooks stay saved on this device.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.danger,
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(l10n.t('logout')),
                    ),
                  ],
                ),
              );
              if (confirmed != true) return;
              await ref.read(authProvider.notifier).logout();
              if (!context.mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const LoginScreen()),
                (_) => false,
              );
            },
            icon: const Icon(Icons.logout_rounded),
            label: Text(l10n.t('logout')),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              'Smart Excel Scan • Offline-First & AES-256 Protected',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
            ),
          ),
        ],
      ),
    );
  }

  void _showBackupRestoreSheet(BuildContext context, WidgetRef ref) {
    showMobileBottomSheet<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final ws = sheetRef.watch(workspaceProvider);
          final settings = sheetRef.watch(appSettingsProvider);
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s8,
              AppTheme.s16,
              AppTheme.s24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cloud_sync_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Backup & Restore',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cloud_upload_outlined),
                  title: const Text('Sync Backup to Google Drive'),
                  subtitle: Text('${ws.pendingSyncCount} pending'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(ctx);
                    _syncProvider(
                      context,
                      ref,
                      CloudProviderType.googleDrive,
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.restore_page_outlined),
                  title: const Text('Restore Encrypted Backup'),
                  subtitle: const Text('Import a .smsbackup.enc archive'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _restoreEncryptedBackup(context, ref);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.wifi_outlined),
                  title: const Text('Auto-Sync on Wi-Fi'),
                  value: settings.autoSyncOnWifi,
                  onChanged: (v) => sheetRef
                      .read(appSettingsProvider.notifier)
                      .setAutoSyncOnWifi(v),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showQuickGuideSheet(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    showMobileBottomSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'How to Use Smart Excel',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (final step in const [
              (
                num: '1',
                title: 'Pick or Create Excel',
                desc: 'Tap Switch on Home or open Sheets to create a new workbook or load from Google Drive.',
              ),
              (
                num: '2',
                title: 'Scan Camera or Gallery',
                desc: 'Open Scan, point at any table, bill, or handwritten list, or pick a photo directly.',
              ),
              (
                num: '3',
                title: 'Edit, Sum & Share',
                desc: 'Tap any cell to edit, search to highlight cells, long-press to select ranges for =SUM, or share .xlsx.',
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: scheme.primary.withValues(alpha: 0.14),
                      child: Text(
                        step.num,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            step.title,
                            style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            step.desc,
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showAppearanceSheet(BuildContext context, WidgetRef ref) {
    final initPal = ref.read(colorPaletteProvider);
    final initCustom = ref.read(customThemeColorsProvider);
    final primaryHexCtrl = TextEditingController(
      text: AppTheme.toHexString(initCustom?.primary ?? initPal.primary),
    );
    final accentHexCtrl = TextEditingController(
      text: AppTheme.toHexString(initCustom?.accent ?? initPal.accent),
    );
    var activeThemeSlot = 0; // 0 = Primary Color, 1 = Accent Color
    var showCustomHex = initCustom != null;

    const themeSwatches = <Color>[
      Color(0xFF1D4ED8),
      Color(0xFF0F766E),
      Color(0xFF0C831F),
      Color(0xFF4338CA),
      Color(0xFF6D28D9),
      Color(0xFFBE185D),
      Color(0xFFDC2626),
      Color(0xFFD97706),
      Color(0xFF0EA5E9),
      Color(0xFF10B981),
      Color(0xFFF59E0B),
      Color(0xFF1E293B),
    ];

    showMobileBottomSheet(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final mode = sheetRef.watch(themeModeProvider);
          final pal = sheetRef.watch(colorPaletteProvider);
          final customColors = sheetRef.watch(customThemeColorsProvider);
          final activePrimary = customColors?.primary ?? pal.primary;
          final activeAccent = customColors?.accent ?? pal.accent;
          final isDarkPreview = mode == ThemeMode.dark ||
              (mode == ThemeMode.system &&
                  MediaQuery.platformBrightnessOf(ctx) == Brightness.dark);
          final previewCard = isDarkPreview
              ? const Color(0xFF1E293B)
              : Colors.white;
          final previewFg = isDarkPreview
              ? const Color(0xFFF8FAFC)
              : const Color(0xFF0F172A);

          return StatefulBuilder(
            builder: (ctx, setLocal) => ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppTheme.s16,
                  AppTheme.s8,
                  AppTheme.s16,
                  AppTheme.s24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.palette_rounded),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Appearance & Theme',
                            style: Theme.of(ctx).textTheme.titleLarge,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Telegram + Blinkit Live Dual Preview
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeInOutCubic,
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: isDarkPreview
                              ? [
                                  const Color(0xFF0B1120),
                                  const Color(0xFF172554).withValues(alpha: 0.45),
                                ]
                              : [
                                  const Color(0xFFF0F7FF),
                                  const Color(0xFFF8FAFC),
                                ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: activePrimary.withValues(alpha: 0.36),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 280),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: activePrimary,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  customColors != null
                                      ? 'Smart Excel • Custom Theme'
                                      : 'Smart Excel • ${pal.label}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Tooltip(
                                message: 'Tap to flip Day / Night',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(20),
                                  onTap: () {
                                    HapticFeedback.mediumImpact();
                                    sheetRef
                                        .read(themeModeProvider.notifier)
                                        .setThemeMode(
                                          isDarkPreview
                                              ? ThemeMode.light
                                              : ThemeMode.dark,
                                        );
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 300),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isDarkPreview
                                          ? const Color(0xFF1E293B)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: activeAccent.withValues(
                                          alpha: 0.55,
                                        ),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AnimatedSwitcher(
                                          duration:
                                              const Duration(milliseconds: 300),
                                          transitionBuilder: (child, anim) =>
                                              RotationTransition(
                                            turns: Tween(begin: 0.65, end: 1.0)
                                                .animate(anim),
                                            child: FadeTransition(
                                              opacity: anim,
                                              child: child,
                                            ),
                                          ),
                                          child: Icon(
                                            isDarkPreview
                                                ? Icons.dark_mode_rounded
                                                : Icons.light_mode_rounded,
                                            key: ValueKey(isDarkPreview),
                                            size: 15,
                                            color: isDarkPreview
                                                ? const Color(0xFF93C5FD)
                                                : const Color(0xFFF59E0B),
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          isDarkPreview ? 'Night' : 'Day',
                                          style: TextStyle(
                                            color: previewFg,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 280),
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: previewCard,
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(
                                color: isDarkPreview
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.black.withValues(alpha: 0.05),
                              ),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color:
                                            activePrimary.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(
                                        Icons.table_chart_rounded,
                                        color: activePrimary,
                                        size: 16,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Invoices_May.xlsx • 12 rows synced',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: previewFg,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.check_circle_rounded,
                                      color: activeAccent,
                                      size: 17,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            activeAccent.withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'Σ ₹1,170',
                                        style: TextStyle(
                                          color: isDarkPreview
                                              ? Colors.white
                                              : activePrimary,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: activePrimary,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Text(
                                        'Quick Scan',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Text(
                      'Display Mode',
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final opt in const [
                          (
                            mode: ThemeMode.light,
                            label: 'White',
                            icon: Icons.light_mode_rounded,
                          ),
                          (
                            mode: ThemeMode.dark,
                            label: 'Dark',
                            icon: Icons.dark_mode_rounded,
                          ),
                          (
                            mode: ThemeMode.system,
                            label: 'Auto',
                            icon: Icons.brightness_auto_rounded,
                          ),
                        ]) ...[
                          if (opt.mode != ThemeMode.light)
                            const SizedBox(width: 8),
                          Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                sheetRef
                                    .read(themeModeProvider.notifier)
                                    .setThemeMode(opt.mode);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 240),
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: mode == opt.mode
                                      ? activePrimary.withValues(alpha: 0.12)
                                      : Theme.of(ctx)
                                          .colorScheme
                                          .surfaceContainerHighest
                                          .withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: mode == opt.mode
                                        ? activePrimary
                                        : Theme.of(ctx)
                                            .colorScheme
                                            .outlineVariant,
                                    width: mode == opt.mode ? 2.0 : 1.0,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    _MiniModePhonePreview(
                                      mode: opt.mode,
                                      primary: activePrimary,
                                      accent: activeAccent,
                                      selected: mode == opt.mode,
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          opt.icon,
                                          size: 14,
                                          color: mode == opt.mode
                                              ? activePrimary
                                              : Theme.of(ctx)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          opt.label,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: mode == opt.mode
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),

                    Text(
                      'Color Accent',
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: AppColorPalette.values.map((p) {
                        final selected = customColors == null && pal == p;
                        return InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            sheetRef
                                .read(colorPaletteProvider.notifier)
                                .setPalette(p);
                            primaryHexCtrl.text = AppTheme.toHexString(p.primary);
                            accentHexCtrl.text = AppTheme.toHexString(p.accent);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? p.primary.withValues(alpha: 0.12)
                                  : Theme.of(ctx)
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: selected
                                    ? p.primary
                                    : Theme.of(ctx).colorScheme.outlineVariant,
                                width: selected ? 1.6 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [p.primary, p.accent],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    ),
                                    shape: BoxShape.circle,
                                  ),
                                  child: selected
                                      ? const Icon(
                                          Icons.check_rounded,
                                          size: 13,
                                          color: Colors.white,
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  p.label,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    // Clean expandable Custom Hex section
                    Container(
                      decoration: BoxDecoration(
                        color: Theme.of(ctx)
                            .colorScheme
                            .surfaceContainerHighest
                            .withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Theme.of(ctx).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () =>
                                setLocal(() => showCustomHex = !showCustomHex),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.colorize_rounded, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Custom 2-Color & Hex Theme',
                                      style: Theme.of(ctx).textTheme.titleSmall,
                                    ),
                                  ),
                                  Icon(
                                    showCustomHex
                                        ? Icons.keyboard_arrow_up_rounded
                                        : Icons.keyboard_arrow_down_rounded,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (showCustomHex)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                avatar: Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    color: activePrimary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                label: const Text('Color 1: Primary'),
                                selected: activeThemeSlot == 0,
                                onSelected: (_) =>
                                    setLocal(() => activeThemeSlot = 0),
                              ),
                              ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                avatar: Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    color: activeAccent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                label: const Text('Color 2: Accent'),
                                selected: activeThemeSlot == 1,
                                onSelected: (_) =>
                                    setLocal(() => activeThemeSlot = 1),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 7,
                            runSpacing: 7,
                            children: [
                              for (final swatch in themeSwatches)
                                InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    final nextP = activeThemeSlot == 0
                                        ? swatch
                                        : activePrimary;
                                    final nextA = activeThemeSlot == 1
                                        ? swatch
                                        : activeAccent;
                                    sheetRef
                                        .read(customThemeColorsProvider.notifier)
                                        .setCustomColors(
                                          primary: nextP,
                                          accent: nextA,
                                        );
                                    primaryHexCtrl.text =
                                        AppTheme.toHexString(nextP);
                                    accentHexCtrl.text =
                                        AppTheme.toHexString(nextA);
                                  },
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: swatch,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: (activeThemeSlot == 0
                                                    ? activePrimary
                                                    : activeAccent) ==
                                                swatch
                                            ? Theme.of(ctx).colorScheme.onSurface
                                            : Theme.of(ctx)
                                                .colorScheme
                                                .outlineVariant,
                                        width: (activeThemeSlot == 0
                                                    ? activePrimary
                                                    : activeAccent) ==
                                                swatch
                                            ? 2.2
                                            : 1.0,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: activeThemeSlot == 0
                                      ? primaryHexCtrl
                                      : accentHexCtrl,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    labelText: activeThemeSlot == 0
                                        ? 'Primary Hex (#RRGGBB)'
                                        : 'Accent Hex (#RRGGBB)',
                                    hintText: '#1D4ED8',
                                    prefixIcon:
                                        const Icon(Icons.tag_rounded, size: 18),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                onPressed: () {
                                  final ctrl = activeThemeSlot == 0
                                      ? primaryHexCtrl
                                      : accentHexCtrl;
                                  final parsed =
                                      AppTheme.tryParseHexColor(ctrl.text);
                                  if (parsed == null) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Enter a valid hex color like #1D4ED8',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  final nextP = activeThemeSlot == 0
                                      ? parsed
                                      : activePrimary;
                                  final nextA = activeThemeSlot == 1
                                      ? parsed
                                      : activeAccent;
                                  sheetRef
                                      .read(customThemeColorsProvider.notifier)
                                      .setCustomColors(
                                        primary: nextP,
                                        accent: nextA,
                                      );
                                  ctrl.text = AppTheme.toHexString(parsed);
                                },
                                child: const Text('Apply Hex'),
                              ),
                            ],
                          ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      primaryHexCtrl.dispose();
      accentHexCtrl.dispose();
    });
  }

  void _showAdvancedSheet(BuildContext context, WidgetRef ref) {
    showMobileBottomSheet(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final settings = sheetRef.watch(appSettingsProvider);
          final ws = sheetRef.watch(workspaceProvider);
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.s16,
                AppTheme.s8,
                AppTheme.s16,
                AppTheme.s24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Row(
                  children: [
                    const Icon(Icons.tune_rounded),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Advanced',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cloud_upload_outlined),
                  title: const Text('Sync Backup to Google Drive'),
                  subtitle: Text('${ws.pendingSyncCount} pending'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(ctx);
                    _syncProvider(
                      context,
                      ref,
                      CloudProviderType.googleDrive,
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.restore_page_outlined),
                  title: const Text('Restore Encrypted Backup'),
                  subtitle: const Text('Import a .smsbackup.enc archive'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _restoreEncryptedBackup(context, ref);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.badge_outlined),
                  title: const Text('PDF Brand Header'),
                  subtitle: Text(ref.read(brandReportConfigProvider).organizationName),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _showBrandReportDialog(context, ref);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.wifi_outlined),
                  title: const Text('Auto-Sync on Wi-Fi'),
                  value: settings.autoSyncOnWifi,
                  onChanged: (v) => sheetRef
                      .read(appSettingsProvider.notifier)
                      .setAutoSyncOnWifi(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.enhanced_encryption_outlined),
                  title: const Text('Encrypt Proof Images'),
                  value: settings.encryptProofImages,
                  onChanged: (v) => sheetRef
                      .read(appSettingsProvider.notifier)
                      .setEncryptProofImages(v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Excel Font & Header Style'),
                  subtitle: Text(
                    '${settings.excelFormatting.fontFamily} • ${settings.excelFormatting.plainWhite ? 'Normal White' : 'Colored Header'}',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(ctx);
                    showExcelFormattingSheet(
                      context,
                      ref,
                      preview: ws.excelPreview,
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: const Text('Sheet Access'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(ctx);
                    showSheetAccessDialog(context, ref);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.history_edu_rounded),
                  title: const Text('Edit Audit Log'),
                  trailing: Text('${ws.auditEntries.length}'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showAuditSheet(context, ref);
                  },
                ),
              ],
            ),
            ),
          );
        },
      ),
    );
  }

  void _showTemplatesSheet(BuildContext context, WidgetRef ref) {
    showMobileBottomSheet(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final ws = sheetRef.watch(workspaceProvider);
          final totalTemplates =
              ws.areaTemplates.length + ws.tableTemplates.length;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(AppTheme.s16),
              children: [
                Row(
                  children: [
                    const Icon(Icons.bookmarks_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Saved Templates ($totalTemplates)',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s8),
                if (totalTemplates == 0)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        'No saved templates yet. Save a scan layout or table grid from Scan to reuse it in 1 tap.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ...ws.areaTemplates.map(
                  (t) => ListTile(
                    leading: const Icon(Icons.crop_free_rounded),
                    title: Text(t.name),
                    subtitle: Text('Col ${t.targetColumn} • ${t.valueType.label}'),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        color: AppTheme.danger,
                      ),
                      onPressed: () async {
                        await sheetRef
                            .read(storageRepositoryProvider)
                            .deleteAreaTemplate(t.id);
                        await sheetRef.read(workspaceProvider.notifier).loadAll();
                      },
                    ),
                  ),
                ),
                ...ws.tableTemplates.map(
                  (t) => ListTile(
                    leading: const Icon(Icons.grid_on_rounded),
                    title: Text(t.name),
                    subtitle: Text(
                      '${t.colDividers.length - 1} columns • ${t.rowDividers.length - 1} rows',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Copy shareable link',
                          icon: const Icon(Icons.share_outlined),
                          onPressed: () async {
                            final link = DocumentPack.encodeTableTemplateLink(t);
                            await Clipboard.setData(ClipboardData(text: link));
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Shareable template link copied!',
                                  ),
                                ),
                              );
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Delete template',
                          icon: const Icon(
                            Icons.delete_outline,
                            color: AppTheme.danger,
                          ),
                          onPressed: () async {
                            await sheetRef
                                .read(workspaceProvider.notifier)
                                .deleteTableTemplate(t.id);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _syncProvider(
    BuildContext context,
    WidgetRef ref,
    CloudProviderType provider,
  ) async {
    final summary =
        await ref.read(workspaceProvider.notifier).runCloudSync(provider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor:
            summary.uploadedToCloud ? AppTheme.accent : AppTheme.primary,
        content: Text(
          '${summary.statusMessage} (${summary.syncedCount} synced)',
        ),
      ),
    );
  }

  Future<void> _showLanguagePickerSheet(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final current = ref.read(localeProvider).languageCode;
    final picked = await showMobilePickerSheet<String>(
      context: context,
      title: AppLocalizations.of(context).t('choose_language'),
      headerIcon: Icons.translate_rounded,
      selectedValue: current,
      options: AppLocalizations.languageDisplayNames.entries
          .map(
            (e) => MobilePickerOption<String>(
              value: e.key,
              label: e.value,
              subtitle: e.key == 'ar' ? 'RTL layout' : null,
            ),
          )
          .toList(),
    );
    if (picked != null) {
      ref.read(localeProvider.notifier).setLocale(Locale(picked));
    }
  }

  Future<void> _restoreEncryptedBackup(
    BuildContext context,
    WidgetRef ref,
  ) async {
    try {
      final picked = await FilePicker.pickFile(type: FileType.any);
      if (picked == null) return;
      final pickedBytes =
          await picked.readAsBytes().catchError((_) => Uint8List(0));
      final bytes = pickedBytes.isNotEmpty
          ? pickedBytes
          : (picked.path != null
              ? await File(picked.path!).readAsBytes()
              : Uint8List(0));
      if (bytes.isEmpty) return;
      final summary = await ref
          .read(workspaceProvider.notifier)
          .restoreFromEncryptedBackupFile(bytes);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text(
            'Restored ${summary.sessionsRestored} sheets, ${summary.resultsRestored} entries, ${summary.templatesRestored} templates.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Backup restore failed: $e'),
        ),
      );
    }
  }

  Future<void> _showBrandReportDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final current = ref.read(brandReportConfigProvider);
    final orgCtrl = TextEditingController(text: current.organizationName);
    final footCtrl = TextEditingController(text: current.footerNote);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('PDF Brand Header'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: orgCtrl,
                decoration: const InputDecoration(labelText: 'Business / Org Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: footCtrl,
                decoration: const InputDecoration(labelText: 'Footer Note'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await ref
                    .read(brandReportConfigProvider.notifier)
                    .updateConfig(
                      BrandReportConfig(
                        organizationName: orgCtrl.text.trim().isEmpty
                            ? 'Smart Excel Scan'
                            : orgCtrl.text.trim(),
                        footerNote: footCtrl.text.trim().isEmpty
                            ? 'Generated by Smart Excel Scan'
                            : footCtrl.text.trim(),
                        accentArgb: current.accentArgb,
                      ),
                    );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      orgCtrl.dispose();
      footCtrl.dispose();
    }
  }

  Future<bool> _verifyIdentityBeforeUnlockDisable(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final sec = ref.read(authSecurityServiceProvider);
    final outcome = await ref
        .read(authProvider.notifier)
        .unlockWithBiometric('Confirm identity to turn off App Lock');
    if (outcome.isSuccess) return true;
    if (!context.mounted) return false;
    final hasPin = await sec.hasPinConfigured();
    if (!hasPin) {
      return outcome.status == BiometricAuthStatus.unavailable;
    }
    if (!context.mounted) return false;

    final pinCtrl = TextEditingController();
    bool? ok;
    try {
      var obscure = true;
      String? err;
      ok = await showMobileBottomSheet<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            AppTheme.s16,
            AppTheme.s8,
            AppTheme.s16,
            MediaQuery.viewInsetsOf(ctx).bottom + AppTheme.s24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Confirm Current PIN',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              const Text('Enter your current PIN to turn off App Lock.'),
              const SizedBox(height: 12),
              TextField(
                controller: pinCtrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                obscureText: obscure,
                maxLength: 6,
                decoration: InputDecoration(
                  labelText: 'Current PIN',
                  errorText: err,
                  suffixIcon: IconButton(
                    onPressed: () => setSheetState(() => obscure = !obscure),
                    icon: Icon(
                      obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () async {
                        final res = await sec.verifyPinWithLockout(pinCtrl.text);
                        if (!ctx.mounted) return;
                        if (res.ok) {
                          Navigator.pop(ctx, true);
                        } else if (res.lockoutSeconds > 0) {
                          setSheetState(
                            () => err = 'Locked for ${res.lockoutSeconds}s.',
                          );
                        } else {
                          setSheetState(
                            () => err =
                                'Incorrect PIN (${res.remainingAttempts} left).',
                          );
                        }
                      },
                      child: const Text('Turn Off Lock'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    } finally {
      pinCtrl.dispose();
    }
    return ok ?? false;
  }

  Future<bool> _showPinDialog(BuildContext context, WidgetRef ref) async {
    final sec = ref.read(authSecurityServiceProvider);
    final hasExisting = await sec.hasPinConfigured();
    if (!context.mounted) return false;

    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var obscure = true;
    String? errorMsg;

    final saved = await showMobileBottomSheet<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            AppTheme.s16,
            AppTheme.s8,
            AppTheme.s16,
            MediaQuery.viewInsetsOf(ctx).bottom + AppTheme.s24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        hasExisting ? 'Change App PIN' : 'Create App PIN',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: obscure ? 'Show PIN' : 'Hide PIN',
                      onPressed: () => setSheetState(() => obscure = !obscure),
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Use 4 to 6 digits (avoid simple patterns like 1234 or 0000).',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                if (hasExisting) ...[
                  TextField(
                    controller: currentCtrl,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    obscureText: obscure,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'Current PIN',
                      prefixIcon: Icon(Icons.lock_clock_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: newCtrl,
                  autofocus: !hasExisting,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  obscureText: obscure,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'New 4–6 Digit PIN',
                    prefixIcon: Icon(Icons.pin_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: confirmCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  obscureText: obscure,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'Confirm New PIN',
                    prefixIcon: Icon(Icons.verified_user_outlined),
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      color: AppTheme.danger,
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: () async {
                          if (hasExisting) {
                            final curRes =
                                await sec.verifyPinWithLockout(currentCtrl.text);
                            if (!curRes.ok) {
                              setSheetState(() {
                                errorMsg = curRes.lockoutSeconds > 0
                                    ? 'Too many wrong attempts. Wait ${curRes.lockoutSeconds}s.'
                                    : 'Current PIN is incorrect (${curRes.remainingAttempts} attempts left).';
                              });
                              return;
                            }
                          }
                          final nextPin = newCtrl.text.trim();
                          final validation =
                              AuthSecurityService.validateNewPin(nextPin);
                          if (validation != null) {
                            setSheetState(() => errorMsg = validation);
                            return;
                          }
                          if (nextPin != confirmCtrl.text.trim()) {
                            setSheetState(
                              () => errorMsg = 'PINs do not match. Re-enter both.',
                            );
                            return;
                          }
                          await sec.savePin(nextPin);
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        },
                        child: const Text('Save PIN'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    currentCtrl.dispose();
    newCtrl.dispose();
    confirmCtrl.dispose();

    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PIN updated and salted securely.')),
      );
      return true;
    }
    return false;
  }

  String _compactAuditText(String raw) {
    return raw
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .join(' • ');
  }

  String _formatAuditTime(DateTime dt) {
    final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final min = dt.minute.toString().padLeft(2, '0');
    final amPm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${dt.day}/${dt.month} $hour12:$min $amPm';
  }

  void _showAuditSheet(BuildContext context, WidgetRef ref) {
    final audits = ref.read(workspaceProvider).auditEntries;
    final expanded = <String>{};
    showMobileBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final scheme = Theme.of(ctx).colorScheme;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    4,
                    AppTheme.s8,
                    AppTheme.s8,
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.history_edu_rounded, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Edit Audit History (${audits.length})',
                          style: Theme.of(ctx).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (audits.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: Text('No edit history logged yet.')),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(AppTheme.s16),
                      itemCount: audits.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final a = audits[index];
                        final isExpanded = expanded.contains(a.id);
                        final oldCompact = _compactAuditText(a.oldValue);
                        final newCompact = _compactAuditText(a.newValue);
                        final isLong = oldCompact.length > 48 ||
                            newCompact.length > 48 ||
                            a.oldValue.contains('\n');
                        return InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: isLong
                              ? () => setSheetState(() {
                                    if (isExpanded) {
                                      expanded.remove(a.id);
                                    } else {
                                      expanded.add(a.id);
                                    }
                                  })
                              : null,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: scheme.outlineVariant),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: scheme.primary
                                            .withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '${a.recordKey} • ${a.fieldName}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: scheme.primary,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      _formatAuditTime(a.timestamp),
                                      style: Theme.of(ctx).textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                if (oldCompact.isNotEmpty)
                                  Text(
                                    'Before: $oldCompact',
                                    maxLines: isExpanded ? 12 : 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(ctx)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                if (oldCompact.isNotEmpty &&
                                    newCompact.isNotEmpty)
                                  const SizedBox(height: 4),
                                Text(
                                  'Saved: $newCompact',
                                  maxLines: isExpanded ? 12 : 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(ctx)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${a.changedByUserName} • ${a.reason}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            Theme.of(ctx).textTheme.labelSmall,
                                      ),
                                    ),
                                    if (isLong)
                                      Text(
                                        isExpanded ? 'Less' : 'More',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: scheme.primary,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TelegramDayNightSwitch extends StatelessWidget {
  final bool isDark;
  final Color accentColor;
  final VoidCallback onToggle;

  const _TelegramDayNightSwitch({
    required this.isDark,
    required this.accentColor,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Day / Night toggle',
      child: GestureDetector(
        onTap: onToggle,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOutCubic,
          width: 52,
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              colors: isDark
                  ? const [Color(0xFF1E293B), Color(0xFF334155)]
                  : [
                      const Color(0xFFBAE6FD),
                      accentColor.withValues(alpha: 0.35),
                    ],
            ),
            border: Border.all(
              color: isDark
                  ? const Color(0xFF60A5FA).withValues(alpha: 0.45)
                  : accentColor.withValues(alpha: 0.4),
            ),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutBack,
            alignment: isDark ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                transitionBuilder: (child, anim) => RotationTransition(
                  turns: Tween(begin: 0.65, end: 1.0).animate(anim),
                  child: ScaleTransition(scale: anim, child: child),
                ),
                child: Icon(
                  isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                  key: ValueKey(isDark),
                  size: 14,
                  color: isDark
                      ? const Color(0xFF93C5FD)
                      : const Color(0xFFF59E0B),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniModePhonePreview extends StatelessWidget {
  final ThemeMode mode;
  final Color primary;
  final Color accent;
  final bool selected;

  const _MiniModePhonePreview({
    required this.mode,
    required this.primary,
    required this.accent,
    required this.selected,
  });

  Widget _halfCard({
    required bool dark,
  }) {
    final bg = dark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final card = dark ? const Color(0xFF1E293B) : Colors.white;
    final line = dark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);
    return Container(
      color: bg,
      padding: const EdgeInsets.all(5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 5,
            width: double.infinity,
            decoration: BoxDecoration(
              color: primary,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(height: 5),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    height: 3.5,
                    width: 24,
                    decoration: BoxDecoration(
                      color: line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Container(
                    height: 3.5,
                    width: 16,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant.withValues(
                alpha: 0.65,
              ),
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (mode == ThemeMode.system)
            Row(
              children: [
                Expanded(child: _halfCard(dark: false)),
                Expanded(child: _halfCard(dark: true)),
              ],
            )
          else
            _halfCard(dark: mode == ThemeMode.dark),
          if (selected)
            Positioned(
              right: 4,
              bottom: 4,
              child: Icon(
                Icons.check_circle_rounded,
                size: 14,
                color: accent,
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingsIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _SettingsIconBadge({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 19, color: color),
    );
  }
}

class _SettingsSectionHeader extends StatelessWidget {
  final String title;

  const _SettingsSectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: scheme.primary,
            ),
      ),
    );
  }
}
