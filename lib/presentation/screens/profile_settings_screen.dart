import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../data/services/ai_assistant_service.dart';
import '../../data/services/auth_security_service.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/user.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/sheet_access_dialog.dart';
import 'ai_assistant_sheet.dart';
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
    final role = user?.role ?? Role.staff;
    final perms = role.permissions;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('profile_title'))),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          // 1. User Profile Header Card
          SmartCard(
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: scheme.primary.withValues(alpha: 0.14),
                  child: Text(
                    (user?.name ?? 'S').substring(0, 1).toUpperCase(),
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
                        user?.name ?? 'Staff User',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        '${role.displayName} • ${user?.department ?? 'CSE'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                StatusPill(
                  label: role == Role.staff ? 'STAFF' : 'ADMIN',
                  color: role == Role.staff ? scheme.primary : scheme.secondary,
                  icon: Icons.verified_user_outlined,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 2. Role & Access Permissions Matrix (Staff vs HOD vs Exam Cell)
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.admin_panel_settings_outlined,
                      color: scheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.t('role_permissions'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () => _showRoleCheckSheet(context, ref, role),
                      child: const Text('Check Roles'),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _PermissionChip(
                      label: 'Scan & OCR',
                      allowed: perms.canScan,
                    ),
                    _PermissionChip(
                      label: 'Edit Marks',
                      allowed: perms.canEditOwnMarks,
                    ),
                    _PermissionChip(
                      label: 'Audit Log',
                      allowed: perms.canViewAuditLog,
                    ),
                    _PermissionChip(
                      label: 'Approve Results',
                      allowed: perms.canApproveResults,
                    ),
                    _PermissionChip(
                      label: 'Grace Rules',
                      allowed: perms.canConfigureGraceRules,
                    ),
                    _PermissionChip(
                      label: 'Revaluation',
                      allowed: perms.canPerformRevaluation,
                    ),
                    _PermissionChip(
                      label: 'Official PDF',
                      allowed: perms.canExportOfficialPdf,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 3. Appearance & Theme (White/Light, Dark, System + 5 Color Themes + Language)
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
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 4. Scanner & OCR Preferences
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    l10n.t('scanner_ocr_prefs'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.volume_up_outlined),
                  title: const Text('Auto Voice Confirm (TTS)'),
                  subtitle: const Text('Read detected marks aloud in English/Tamil'),
                  value: settings.autoVoiceConfirm,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoVoiceConfirm(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.auto_fix_high_outlined),
                  title: const Text('Auto-Fix Low Light & Blur'),
                  subtitle: const Text('Isolate image enhancement before OCR'),
                  value: settings.autoFixLowLight,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoFixLowLight(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.center_focus_strong_outlined),
                  title: const Text('Auto-Capture When Stable'),
                  subtitle: const Text('Start camera with hands-free capture'),
                  value: settings.autoCaptureDefault,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoCaptureDefault(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.brightness_6_outlined),
                  title: const Text('Default Dark-Hall Mode'),
                  subtitle: const Text('Boost guide contrast in dim exam halls'),
                  value: settings.darkHallDefault,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setDarkHallDefault(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.enhanced_encryption_outlined),
                  title: const Text('AES-256 Proof Encryption'),
                  subtitle: const Text('Encrypt cropped booklet images on device'),
                  value: settings.encryptProofImages,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setEncryptProofImages(v),
                ),
                const Divider(height: 1),
                SwitchListTile(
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
          const SizedBox(height: AppTheme.s16),

          // 4B. MarkGPT AI Assistant & Cloud API Settings (ChatGPT / Gemini / Offline)
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'MarkGPT AI Assistant & Cloud API',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          showDragHandle: true,
                          builder: (_) => const AiAssistantSheet(),
                        );
                      },
                      child: const Text('Open Chat'),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s8),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AiProviderMode>(
                    segments: const [
                      ButtonSegment(
                        value: AiProviderMode.offlineSmart,
                        label: Text('Offline'),
                      ),
                      ButtonSegment(
                        value: AiProviderMode.openAiChatGpt,
                        label: Text('ChatGPT'),
                      ),
                      ButtonSegment(
                        value: AiProviderMode.googleGemini,
                        label: Text('Gemini'),
                      ),
                    ],
                    selected: {settings.aiProviderMode},
                    onSelectionChanged: (modes) {
                      ref
                          .read(appSettingsProvider.notifier)
                          .setAiProviderMode(modes.first);
                    },
                  ),
                ),
                const SizedBox(height: AppTheme.s8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.vpn_key_outlined),
                  title: const Text('Cloud AI API Key (Optional)'),
                  subtitle: Text(
                    'Model: ${settings.aiModelName} • Falls back offline if disconnected',
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => _showAiKeyDialog(context, ref),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('AI Replies in Tamil (தமிழ்)'),
                  value: settings.aiReplyInTamil,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAiReplyInTamil(v),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 4C. College / Institution Header & Auto-Sync Settings
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.account_balance_outlined),
                  title: const Text('College / Institution Profile'),
                  subtitle: Text(
                    '${settings.institutionName} (${settings.institutionCode})',
                  ),
                  trailing: Icon(
                    perms.canApproveResults
                        ? Icons.edit_outlined
                        : Icons.lock_outline,
                  ),
                  onTap: () {
                    if (!perms.canApproveResults) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Restricted: HOD or Exam Cell role required to edit College Profile.',
                          ),
                        ),
                      );
                      return;
                    }
                    _showInstitutionDialog(context, ref);
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.wifi_outlined),
                  title: const Text('Auto-Sync Backup on Wi-Fi'),
                  subtitle: const Text(
                    'Upload queued encrypted results automatically online',
                  ),
                  value: settings.autoSyncOnWifi,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoSyncOnWifi(v),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 5. Security & Mobile Biometrics
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.lock_outline_rounded),
                  title: Text(l10n.t('security_lock')),
                  subtitle: const Text('Update 4-digit PIN (default 1234)'),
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
                        cap?.displayLabel ?? 'Fingerprint / Face lock on resume',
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
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.phonelink_lock_rounded),
                  title: const Text('Test Biometric / Lock App Now'),
                  subtitle: const Text('Preview fingerprint & PIN lock overlay'),
                  trailing: const Icon(Icons.play_arrow_rounded),
                  onTap: () {
                    ref.read(authProvider.notifier).setBiometricLockEnabled(true);
                    ref.read(authProvider.notifier).lockAppIfEnabled();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 6. Cloud Backup (Google Drive / OneDrive) & Offline Sync Queue
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      l10n.t('cloud_backup'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Spacer(),
                    StatusPill(
                      label: '${ws.pendingSyncCount} Pending',
                      color: ws.pendingSyncCount == 0
                          ? scheme.secondary
                          : AppTheme.warning,
                    ),
                  ],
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
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 7. Templates, Grace Rules (Role-Guarded) & Audit History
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
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showSheetAccessDialog(context, ref),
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
                ListTile(
                  leading: Icon(
                    perms.canConfigureGraceRules
                        ? Icons.rule_folder_outlined
                        : Icons.lock_person_outlined,
                    color: perms.canConfigureGraceRules
                        ? null
                        : AppTheme.warning,
                  ),
                  title: Text(l10n.t('grace_rules')),
                  subtitle: Text(
                    perms.canConfigureGraceRules
                        ? 'Max ${ws.graceRule.maxGracePerSubject.toStringAsFixed(0)}/subject • ${ws.graceRule.maxTotalGracePerSemester.toStringAsFixed(0)}/sem'
                        : 'HOD / Exam Cell role required to edit',
                  ),
                  trailing: Icon(
                    perms.canConfigureGraceRules
                        ? Icons.chevron_right_rounded
                        : Icons.lock_outline,
                  ),
                  onTap: () {
                    if (!perms.canConfigureGraceRules) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Restricted: Only HOD or Exam Cell can modify college grace rules.',
                          ),
                        ),
                      );
                      return;
                    }
                    _showGraceDialog(context, ref);
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.history_edu_rounded),
                  title: Text(l10n.t('audit_history')),
                  subtitle: Text('${ws.auditEntries.length} logged changes'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showAuditSheet(context, ref),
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

  void _showRoleCheckSheet(
    BuildContext context,
    WidgetRef ref,
    Role activeRole,
  ) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(AppTheme.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Role-Based Access Comparison',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: AppTheme.s8),
            const Text(
              'Compare Staff vs HOD vs Exam Cell (Admin) permissions:',
            ),
            const SizedBox(height: AppTheme.s16),
            ...Role.values.map((r) {
              final p = r.permissions;
              final isCurrent = r == activeRole;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SmartCard(
                  borderColor: isCurrent
                      ? Theme.of(ctx).colorScheme.primary
                      : null,
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            r.displayName,
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                          const Spacer(),
                          if (isCurrent)
                            StatusPill(
                              label: 'ACTIVE',
                              color: Theme.of(ctx).colorScheme.primary,
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Scan: ${p.canScan ? "Yes" : "No"} • '
                        'Approve: ${p.canApproveResults ? "Yes" : "No"} • '
                        'Grace Rules: ${p.canConfigureGraceRules ? "Yes" : "No"} • '
                        'Official PDF: ${p.canExportOfficialPdf ? "Yes" : "No"}',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  void _showTemplatesSheet(BuildContext context, WidgetRef ref) {
    final ws = ref.read(workspaceProvider);
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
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
              subtitle: Text('${t.subjectCode} • Col ${t.targetColumn}'),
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
    );
  }

  Future<void> _showAiKeyDialog(BuildContext context, WidgetRef ref) async {
    final existing =
        await ref.read(authSecurityServiceProvider).readAiApiKey() ?? '';
    if (!context.mounted) return;
    final keyCtrl = TextEditingController(text: existing);
    final modelCtrl = TextEditingController(
      text: ref.read(appSettingsProvider).aiModelName,
    );

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cloud AI Key & Model'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: keyCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'OpenAI / Gemini API Key',
                hintText: 'Stored encrypted in Android Keystore',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: modelCtrl,
              decoration: const InputDecoration(
                labelText: 'Model Name',
                hintText: 'gpt-4o-mini or gemini-2.5-flash',
              ),
            ),
          ],
        ),
        actions: [
          if (existing.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'clear'),
              child: const Text('Clear Key'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (action == 'clear') {
      await ref.read(authSecurityServiceProvider).clearAiApiKey();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cloud AI key cleared.')),
        );
      }
    } else if (action == 'save') {
      await ref.read(authSecurityServiceProvider).saveAiApiKey(keyCtrl.text);
      ref
          .read(appSettingsProvider.notifier)
          .setAiModelName(modelCtrl.text);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cloud AI settings saved securely.')),
        );
      }
    }
  }

  Future<void> _showInstitutionDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final s = ref.read(appSettingsProvider);
    final nameCtrl = TextEditingController(text: s.institutionName);
    final codeCtrl = TextEditingController(text: s.institutionCode);
    final addrCtrl = TextEditingController(text: s.institutionAddress);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('College / Institution Profile'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'College Name'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: codeCtrl,
              decoration: const InputDecoration(labelText: 'Institution Code'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: addrCtrl,
              decoration: const InputDecoration(labelText: 'Address'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      ref.read(appSettingsProvider.notifier).updateInstitution(
            name: nameCtrl.text,
            code: codeCtrl.text,
            address: addrCtrl.text,
          );
    }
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
        backgroundColor: AppTheme.accent,
        content: Text(
          'Encrypted backup created & ${summary.syncedCount} items synced.',
        ),
      ),
    );
  }

  Future<void> _showPinDialog(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Set New PIN'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 6,
          decoration: const InputDecoration(labelText: '4-6 digit PIN'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save PIN'),
          ),
        ],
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

  Future<void> _showGraceDialog(BuildContext context, WidgetRef ref) async {
    final rule = ref.read(workspaceProvider).graceRule;
    final perSubCtrl = TextEditingController(
      text: rule.maxGracePerSubject.toStringAsFixed(0),
    );
    final perSemCtrl = TextEditingController(
      text: rule.maxTotalGracePerSemester.toStringAsFixed(0),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Configure Grace Marks'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: perSubCtrl,
              keyboardType: TextInputType.number,
              decoration:
                  const InputDecoration(labelText: 'Max Grace per Subject'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: perSemCtrl,
              keyboardType: TextInputType.number,
              decoration:
                  const InputDecoration(labelText: 'Max Grace per Semester'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(workspaceProvider.notifier).updateGraceRule(
            rule.copyWith(
              maxGracePerSubject: double.tryParse(perSubCtrl.text) ?? 5,
              maxTotalGracePerSemester: double.tryParse(perSemCtrl.text) ?? 10,
            ),
          );
    }
  }

  void _showAuditSheet(BuildContext context, WidgetRef ref) {
    final audits = ref.read(workspaceProvider).auditEntries;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView.builder(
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
              '${a.registerNumber} • ${a.fieldName}: ${a.oldValue} → ${a.newValue}',
            ),
            subtitle:
                Text('${a.changedByUserName} (${a.changedByRole}) • ${a.reason}'),
          );
        },
      ),
    );
  }
}

class _PermissionChip extends StatelessWidget {
  final String label;
  final bool allowed;

  const _PermissionChip({
    required this.label,
    required this.allowed,
  });

  @override
  Widget build(BuildContext context) {
    return StatusPill(
      label: label,
      color: allowed ? AppTheme.accent : AppTheme.warning,
      icon: allowed ? Icons.check_circle_outline : Icons.lock_outline,
    );
  }
}
