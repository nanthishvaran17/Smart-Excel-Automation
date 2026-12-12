import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../domain/entities/reports.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import 'login_screen.dart';

class ProfileSettingsScreen extends ConsumerWidget {
  const ProfileSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final auth = ref.watch(authProvider);
    final locale = ref.watch(localeProvider);
    final themeMode = ref.watch(themeModeProvider);
    final ws = ref.watch(workspaceProvider);
    final user = auth.user;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('profile_title'))),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          // User Profile Header Card
          SmartCard(
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: AppTheme.primary.withValues(alpha: 0.14),
                  child: Text(
                    (user?.name ?? 'S').substring(0, 1).toUpperCase(),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primary,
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
                        '${user?.role.displayName ?? 'Staff'} • ${user?.department ?? 'CSE'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const StatusPill(
                  label: 'AES-256',
                  color: AppTheme.accent,
                  icon: Icons.verified_user_outlined,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Telegram-clean grouped settings
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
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
                ListTile(
                  leading: const Icon(Icons.dark_mode_outlined),
                  title: Text(l10n.t('theme')),
                  subtitle: Text(
                    themeMode == ThemeMode.dark ? 'Dark Mode' : 'Light Mode',
                  ),
                  trailing: Switch(
                    value: themeMode == ThemeMode.dark,
                    onChanged: (_) =>
                        ref.read(themeModeProvider.notifier).toggle(),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.lock_outline_rounded),
                  title: Text(l10n.t('security_lock')),
                  subtitle: const Text('Update 4-digit PIN & Fingerprint lock'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showPinDialog(context, ref),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Cloud Backup (Google Drive / OneDrive) & Offline Sync Queue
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
                          ? AppTheme.accent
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

          // Grace Rules & Audit History
          SmartCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.rule_folder_outlined),
                  title: Text(l10n.t('grace_rules')),
                  subtitle: Text(
                    'Max ${ws.graceRule.maxGracePerSubject.toStringAsFixed(0)}/subject • ${ws.graceRule.maxTotalGracePerSemester.toStringAsFixed(0)}/sem',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showGraceDialog(context, ref),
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
            leading: const Icon(Icons.edit_note_rounded, color: AppTheme.primary),
            title: Text(
              '${a.registerNumber} • ${a.fieldName}: ${a.oldValue} → ${a.newValue}',
            ),
            subtitle: Text('${a.changedByUserName} (${a.changedByRole}) • ${a.reason}'),
          );
        },
      ),
    );
  }
}
