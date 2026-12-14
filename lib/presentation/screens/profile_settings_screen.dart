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
import '../widgets/excel_power_sheets.dart';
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
        (googleAcc?.displayName ?? user?.name ?? '').trim().isNotEmpty
            ? (googleAcc?.displayName ?? user?.name ?? '').trim()
            : 'Smart Excel User';
    final initialChar = displayName[0].toUpperCase();
    final displayEmail = googleAcc?.email ??
        (user?.email.isNotEmpty == true ? user!.email : 'Offline Mode');

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('profile_title'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s32,
        ),
        children: [
          // 1. Single Clean Account Card (no duplicate Google block below)
          SmartCard(
            padding: const EdgeInsets.all(14),
            child: Row(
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
          ),

          // 2. General (1-by-1 neat rows)
          _SettingsSectionHeader(title: l10n.t('general_section')),
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  leading: const Icon(Icons.translate_rounded),
                  title: Text(l10n.t('language')),
                  onTap: () =>
                      ref.read(localeProvider.notifier).toggleLanguage(),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        locale.languageCode == 'ta' ? 'தமிழ்' : 'English',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: locale.languageCode == 'ta',
                        onChanged: (_) =>
                            ref.read(localeProvider.notifier).toggleLanguage(),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.t('theme'),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ThemeMode>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                          segments: const [
                            ButtonSegment(
                              value: ThemeMode.light,
                              icon: Icon(Icons.light_mode_outlined, size: 17),
                              label: Text('White'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.dark,
                              icon: Icon(Icons.dark_mode_outlined, size: 17),
                              label: Text('Dark'),
                            ),
                            ButtonSegment(
                              value: ThemeMode.system,
                              icon: Icon(Icons.brightness_auto_outlined, size: 17),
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
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 38,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: AppColorPalette.values.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            final p = AppColorPalette.values[idx];
                            final selected = palette == p;
                            return ChoiceChip(
                              selected: selected,
                              showCheckmark: false,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                ref
                                    .read(colorPaletteProvider.notifier)
                                    .setPalette(p);
                              },
                              avatar: CircleAvatar(
                                backgroundColor: p.primary,
                                radius: 9,
                                child: selected
                                    ? const Icon(
                                        Icons.check,
                                        size: 11,
                                        color: Colors.white,
                                      )
                                    : null,
                              ),
                              label: Text(p.label),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                SwitchListTile(
                  secondary: const Icon(Icons.text_fields_rounded),
                  title: Text(l10n.t('large_text')),
                  value: settings.largeFontAccessibility,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setLargeFontAccessibility(v),
                ),
              ],
            ),
          ),

          // 3. Scanner (short, direct 1-by-1 rows)
          _SettingsSectionHeader(title: l10n.t('scanner_section')),
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.flash_on_outlined),
                  title: Text(l10n.t('quick_save')),
                  subtitle: Text(l10n.t('quick_save_sub')),
                  value: settings.skipPopupQuickConvert,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setSkipPopupQuickConvert(v),
                ),
                const Divider(),
                SwitchListTile(
                  secondary: const Icon(Icons.center_focus_strong_outlined),
                  title: Text(l10n.t('auto_scan')),
                  subtitle: Text(l10n.t('auto_scan_sub')),
                  value: settings.autoCaptureDefault,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoCaptureDefault(v),
                ),
                const Divider(),
                SwitchListTile(
                  secondary: const Icon(Icons.auto_fix_high_outlined),
                  title: Text(l10n.t('enhance_image')),
                  subtitle: Text(l10n.t('enhance_image_sub')),
                  value: settings.autoFixLowLight,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoFixLowLight(v),
                ),
                const Divider(),
                SwitchListTile(
                  secondary: const Icon(Icons.volume_up_outlined),
                  title: Text(l10n.t('voice_readback')),
                  value: settings.autoVoiceConfirm,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .setAutoVoiceConfirm(v),
                ),
              ],
            ),
          ),

          // 4. Security & Data (clean 1-by-1 rows)
          _SettingsSectionHeader(title: l10n.t('security_section')),
          StatefulBuilder(
            builder: (secCtx, setSecurityState) => SmartCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  FutureBuilder<BiometricCapability>(
                    future: ref
                        .read(authSecurityServiceProvider)
                        .getBiometricCapability(),
                    builder: (context, snap) {
                      return SwitchListTile(
                        secondary: Icon(
                          Icons.fingerprint_rounded,
                          color: scheme.secondary,
                        ),
                        title: Text(l10n.t('app_lock')),
                        subtitle: Text(
                          snap.data?.displayLabel ?? 'Fingerprint or PIN on open',
                        ),
                        value: auth.biometricLockEnabled,
                        onChanged: (enabled) async {
                          final sec = ref.read(authSecurityServiceProvider);
                          if (enabled) {
                            final hasCustomPin = await sec.hasPinConfigured();
                            if (!hasCustomPin) {
                              if (!context.mounted) return;
                              final pinCreated =
                                  await _showPinDialog(context, ref);
                              if (!pinCreated) return;
                              setSecurityState(() {});
                            }
                            if (!context.mounted) return;
                            final outcome = await ref
                                .read(authProvider.notifier)
                                .unlockWithBiometric(
                                  'Confirm fingerprint to enable App Lock',
                                );
                            if (!context.mounted) return;
                            if (!outcome.isSuccess &&
                                outcome.status !=
                                    BiometricAuthStatus.unavailable) {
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
                      );
                    },
                  ),
                  const Divider(),
                  FutureBuilder<bool>(
                    future: ref
                        .read(authSecurityServiceProvider)
                        .hasPinConfigured(),
                    builder: (context, pinSnap) {
                      final hasPin = pinSnap.data ?? false;
                      return ListTile(
                        leading: const Icon(Icons.lock_outline_rounded),
                        title: Text(l10n.t('change_pin')),
                        subtitle: Text(
                          hasPin
                              ? 'Custom 4–6 digit PIN active'
                              : 'Not set yet — tap to create PIN',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () async {
                          final changed = await _showPinDialog(context, ref);
                          if (changed) setSecurityState(() {});
                        },
                      );
                    },
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.bookmarks_outlined),
                    title: Text(l10n.t('saved_templates_title')),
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
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.tune_rounded),
                    title: Text(l10n.t('advanced')),
                    subtitle: Text(l10n.t('advanced_sub')),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _showAdvancedSheet(context, ref),
                  ),
                ],
              ),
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
                Text(
                  'Advanced',
                  style: Theme.of(ctx).textTheme.titleLarge,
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
    if (!hasPin) return true;
    if (!context.mounted) return false;

    final pinCtrl = TextEditingController();
    var obscure = true;
    String? err;
    final ok = await showMobileBottomSheet<bool>(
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
    pinCtrl.dispose();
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
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: scheme.primary,
            ),
      ),
    );
  }
}
