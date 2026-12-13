import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/auth_security_service.dart';
import '../../domain/entities/reports.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/google_drive_picker_sheet.dart';
import '../widgets/sheet_access_dialog.dart';
import 'login_screen.dart';

class ProfileSettingsScreen extends ConsumerWidget {
  const ProfileSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final auth = ref.watch(authProvider);
    final locale = ref.watch(localeProvider);
    final themeMode = ref.watch(themeModeProvider);
    final palette = ref.watch(colorPaletteProvider);
    final settings = ref.watch(appSettingsProvider);
    final ws = ref.watch(workspaceProvider);
    final user = auth.user;
    final googleAcc = ws.googleAccount;
    final scheme = Theme.of(context).colorScheme;
    final displayName =
        googleAcc?.displayName ?? user?.name ?? 'Smart Excel User';
    final displayEmail =
        googleAcc?.email ?? (user?.email.isNotEmpty == true ? user!.email : 'Offline Mode');

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('profile_title'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s16,
          AppTheme.s16,
          AppTheme.s32,
        ),
        children: [
          // 1. Account Header Card
          SmartCard(
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: scheme.primary.withValues(alpha: 0.14),
                  child: Text(
                    displayName.substring(0, 1).toUpperCase(),
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: scheme.primary,
                    ),
                  ),
                ),
                const SizedBox(width: AppTheme.s16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        style: Theme.of(context).textTheme.titleLarge,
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
                const SizedBox(width: AppTheme.s8),
                StatusPill(
                  label: googleAcc != null ? 'GOOGLE' : 'OFFLINE',
                  color: googleAcc != null ? AppTheme.accent : scheme.primary,
                  icon: googleAcc != null
                      ? Icons.cloud_done_outlined
                      : Icons.offline_pin_outlined,
                ),
              ],
            ),
          ),

          // SECTION 1: GOOGLE ACCOUNT & CLOUD SYNC
          const _SettingsSectionHeader(title: 'GOOGLE ACCOUNT & CLOUD SYNC'),
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.t('cloud_backup'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: '${ws.pendingSyncCount} Pending',
                      color: ws.pendingSyncCount == 0
                          ? scheme.secondary
                          : AppTheme.warning,
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (googleAcc != null
                            ? AppTheme.accent
                            : scheme.primary)
                        .withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        googleAcc != null
                            ? (googleAcc.hasDriveAccess
                                ? Icons.verified_user_rounded
                                : Icons.lock_open_rounded)
                            : Icons.account_circle_outlined,
                        color: googleAcc != null
                            ? (googleAcc.hasDriveAccess
                                ? AppTheme.accent
                                : AppTheme.warning)
                            : scheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              googleAcc != null
                                  ? (googleAcc.displayName ?? 'Google Connected')
                                  : 'Google Account Not Signed In',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              googleAcc != null
                                  ? (googleAcc.hasDriveAccess
                                      ? '${googleAcc.email} • Drive & Sheets Ready'
                                      : '${googleAcc.email} • Grant Drive Access needed')
                                  : 'Sign in once for Drive Sheets & live sync',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            showGoogleDrivePickerSheet(context, ref),
                        child: Text(
                          googleAcc == null
                              ? 'Sign In'
                              : (googleAcc.hasDriveAccess
                                  ? 'Drive Files'
                                  : 'Grant Access'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppTheme.s8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _syncProvider(
                          context,
                          ref,
                          CloudProviderType.googleDrive,
                        ),
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: const Text('Google Drive'),
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _syncProvider(
                          context,
                          ref,
                          CloudProviderType.oneDrive,
                        ),
                        icon: const Icon(Icons.cloud_done_outlined),
                        label: const Text('OneDrive'),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.wifi_outlined),
                  title: const Text('Auto-Sync on Wi-Fi'),
                  subtitle: const Text(
                    'Upload updated Excel & backups automatically online',
                  ),
                  value: settings.autoSyncOnWifi,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoSyncOnWifi(v),
                ),
              ],
            ),
          ),

          // SECTION 2: SCANNER & QUICK CONVERT
          const _SettingsSectionHeader(title: 'SCANNER & QUICK CONVERT'),
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.flash_on_outlined),
                  title: const Text('Instant Save After Selecting Sheet'),
                  subtitle: const Text(
                    'Skip selection popup on repeat scans once sheet & columns are set',
                  ),
                  value: settings.skipPopupQuickConvert,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setSkipPopupQuickConvert(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.center_focus_strong_outlined),
                  title: const Text('Auto-Capture Directly to Sheet'),
                  subtitle: const Text(
                    'Automatically capture & save stable frames straight to Excel',
                  ),
                  value: settings.autoCaptureDefault,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoCaptureDefault(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.auto_fix_high_outlined),
                  title: const Text('Auto-Fix Low Light & Blur'),
                  subtitle: const Text('Enhance clarity & deskew before OCR'),
                  value: settings.autoFixLowLight,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoFixLowLight(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.volume_up_outlined),
                  title: const Text('Voice Readback (TTS)'),
                  subtitle: const Text('Read scanned values aloud in English/Tamil'),
                  value: settings.autoVoiceConfirm,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoVoiceConfirm(v),
                ),
              ],
            ),
          ),

          // SECTION 3: APPEARANCE & LANGUAGE
          const _SettingsSectionHeader(title: 'APPEARANCE & LANGUAGE'),
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.t('appearance'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppTheme.s16),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.light,
                        icon: Icon(Icons.light_mode_outlined),
                        label: Text('White'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        icon: Icon(Icons.dark_mode_outlined),
                        label: Text('Dark'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.system,
                        icon: Icon(Icons.brightness_auto_outlined),
                        label: Text('Auto'),
                      ),
                    ],
                    selected: {themeMode},
                    onSelectionChanged: (modes) {
                      HapticFeedback.selectionClick();
                      ref
                          .read(themeModeProvider.notifier)
                          .setThemeMode(modes.first);
                    },
                  ),
                ),
                const SizedBox(height: AppTheme.s16),
                Text(
                  l10n.t('theme_color'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: AppTheme.s8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: AppColorPalette.values.map((p) {
                    final selected = palette == p;
                    return ChoiceChip(
                      selected: selected,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        ref.read(colorPaletteProvider.notifier).setPalette(p);
                      },
                      avatar: CircleAvatar(
                        backgroundColor: p.primary,
                        radius: 10,
                        child: selected
                            ? const Icon(
                                Icons.check,
                                size: 12,
                                color: Colors.white,
                              )
                            : null,
                      ),
                      label: Text(p.label),
                    );
                  }).toList(),
                ),
                const Divider(height: 24),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.translate_rounded),
                  title: Text(l10n.t('language')),
                  subtitle: Text(
                    locale.languageCode == 'ta' ? 'தமிழ் (Tamil)' : 'English',
                  ),
                  trailing: Switch(
                    value: locale.languageCode == 'ta',
                    onChanged: (_) =>
                        ref.read(localeProvider.notifier).toggleLanguage(),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.text_fields_rounded),
                  title: const Text('Large Thumb-Friendly Text'),
                  subtitle: const Text('Boost text scale by 15% across screens'),
                  value: settings.largeFontAccessibility,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setLargeFontAccessibility(v),
                ),
              ],
            ),
          ),

          // SECTION 4: WORKBOOK, TEMPLATES & SECURITY
          const _SettingsSectionHeader(title: 'TEMPLATES, AUDIT & SECURITY'),
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: const Text('Workbook Access & Ownership'),
                  subtitle: Text(
                    ws.activeSheetPolicy == null
                        ? 'Configure Edit / View Only / Restricted'
                        : '${ws.activeSheetPolicy!.accessMode.label} • Owner: ${ws.activeSheetPolicy!.ownerName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showSheetAccessDialog(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.history_edu_rounded),
                  title: Text(l10n.t('audit_history')),
                  subtitle: Text('${ws.auditEntries.length} logged edits'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showAuditSheet(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.bookmarks_outlined),
                  title: const Text('Saved Area & Table Templates'),
                  subtitle: Text(
                    '${ws.areaTemplates.length} area • ${ws.tableTemplates.length} table formats',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showTemplatesSheet(context, ref),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.enhanced_encryption_outlined),
                  title: const Text('AES-256 Proof Encryption'),
                  subtitle: const Text('Encrypt scanned proof images on device'),
                  value: settings.encryptProofImages,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setEncryptProofImages(v),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.lock_outline_rounded),
                  title: Text(l10n.t('security_lock')),
                  subtitle: const Text('Set 4-digit PIN (default 1234)'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showPinDialog(context, ref),
                ),
                const Divider(height: 1),
                FutureBuilder<BiometricCapability>(
                  future: ref
                      .read(authSecurityServiceProvider)
                      .getBiometricCapability(),
                  builder: (context, snap) {
                    final cap = snap.data;
                    return SwitchListTile(
                      secondary: Icon(
                        Icons.fingerprint_rounded,
                        color: scheme.secondary,
                      ),
                      title: Text(l10n.t('biometric_lock')),
                      subtitle: Text(
                        cap?.displayLabel ?? 'Optional fingerprint / PIN lock on resume',
                      ),
                      value: auth.biometricLockEnabled,
                      onChanged: (enabled) async {
                        if (enabled) {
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
                        }
                        await ref
                            .read(authProvider.notifier)
                            .setBiometricLockEnabled(enabled);
                      },
                    );
                  },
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
        ],
      ),
    );
  }

  void _showTemplatesSheet(BuildContext context, WidgetRef ref) {
    final ws = ref.read(workspaceProvider);
    showMobileBottomSheet(
      context: context,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(AppTheme.s16),
          children: [
            Text(
              'Saved Templates',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: AppTheme.s8),
            if (ws.areaTemplates.isEmpty && ws.tableTemplates.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No saved templates yet.')),
              ),
            ...ws.areaTemplates.map(
              (t) => ListTile(
                leading: const Icon(Icons.crop_free_rounded),
                title: Text(t.name),
                subtitle: Text('Col ${t.targetColumn} • ${t.valueType.label}'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: AppTheme.danger),
                  onPressed: () async {
                    await ref
                        .read(storageRepositoryProvider)
                        .deleteAreaTemplate(t.id);
                    await ref.read(workspaceProvider.notifier).loadAll();
                    if (ctx.mounted) Navigator.pop(ctx);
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
              ),
            ),
          ],
        ),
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

  Future<void> _showPinDialog(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController();
    final pin = await showMobileBottomSheet<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Set New PIN',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 6,
                decoration: const InputDecoration(labelText: '4-6 digit PIN'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                      child: const Text('Save PIN'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (pin != null && pin.length >= 4) {
      await ref.read(authSecurityServiceProvider).savePin(pin);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PIN updated securely.')),
        );
      }
    }
  }

  void _showAuditSheet(BuildContext context, WidgetRef ref) {
    final audits = ref.read(workspaceProvider).auditEntries;
    showMobileBottomSheet(
      context: context,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.s16,
                4,
                AppTheme.s16,
                AppTheme.s8,
              ),
              child: Text(
                'Edit Audit History',
                style: Theme.of(ctx).textTheme.titleLarge,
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
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(AppTheme.s16),
                  itemCount: audits.length,
                  itemBuilder: (context, index) {
                    final a = audits[index];
                    return ListTile(
                      leading: Icon(
                        Icons.edit_note_rounded,
                        color: Theme.of(ctx).colorScheme.primary,
                      ),
                      title: Text(
                        '${a.recordKey} • ${a.fieldName}: ${a.oldValue} → ${a.newValue}',
                      ),
                      subtitle: Text(
                        '${a.changedByUserName} • ${a.reason}',
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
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
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: scheme.primary,
            ),
      ),
    );
  }
}
