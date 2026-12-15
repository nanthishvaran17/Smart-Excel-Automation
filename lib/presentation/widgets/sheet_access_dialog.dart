import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/user.dart';
import '../providers/app_providers.dart';

/// Shows the workbook's Access Level (Edit / View Only / Restricted)
/// and Ownership Transfer bottom sheet.
Future<void> showSheetAccessDialog(BuildContext context, WidgetRef ref) {
  return showMobileBottomSheet<void>(
    context: context,
    builder: (_) => const _SheetAccessSheet(),
  );
}

class _SheetAccessSheet extends ConsumerStatefulWidget {
  const _SheetAccessSheet();

  @override
  ConsumerState<_SheetAccessSheet> createState() => _SheetAccessSheetState();
}

class _SheetAccessSheetState extends ConsumerState<_SheetAccessSheet> {
  late SheetAccessMode _mode;
  late TextEditingController _editorsCtrl;
  late TextEditingController _newOwnerNameCtrl;
  late TextEditingController _newOwnerEmailCtrl;
  Role _newOwnerRole = Role.owner;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final policy = ref.read(workspaceProvider).activeSheetPolicy;
    _mode = policy?.accessMode ?? SheetAccessMode.edit;
    _editorsCtrl = TextEditingController(
      text: (policy?.allowedEditorEmails ?? const []).join(', '),
    );
    _newOwnerNameCtrl = TextEditingController();
    _newOwnerEmailCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _editorsCtrl.dispose();
    _newOwnerNameCtrl.dispose();
    _newOwnerEmailCtrl.dispose();
    super.dispose();
  }

  List<String> _parseEmails(String raw) {
    return raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  Future<void> _saveAccess() async {
    setState(() => _isSaving = true);
    try {
      await ref.read(workspaceProvider.notifier).updateActiveSheetAccessMode(
            mode: _mode,
            allowedEditorEmails: _parseEmails(_editorsCtrl.text),
          );
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text('Sheet access updated to ${_mode.label}'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
      );
    }
  }

  Future<void> _transferOwnership() async {
    if (_newOwnerNameCtrl.text.trim().isEmpty ||
        _newOwnerEmailCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.warning,
          content: Text('Enter both new owner name and email.'),
        ),
      );
      return;
    }
    setState(() => _isSaving = true);
    try {
      await ref.read(workspaceProvider.notifier).transferActiveSheetOwnership(
            newOwnerName: _newOwnerNameCtrl.text.trim(),
            newOwnerEmail: _newOwnerEmailCtrl.text.trim(),
            newOwnerRole: _newOwnerRole,
          );
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text(
            'Ownership transferred to ${_newOwnerNameCtrl.text.trim()}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final user = ref.watch(authProvider).user;
    final policy = ws.activeSheetPolicy;
    final canManage = policy?.canManagePolicy(
          user,
          activeGoogleEmail: ws.googleAccount?.email,
        ) ??
        true;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Padding(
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
              Row(
                children: [
                  const Icon(
                    Icons.admin_panel_settings_outlined,
                    color: AppTheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Sheet Access & Ownership',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (policy != null) ...[
                SmartCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        policy.sheetLabel,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Owner: ${policy.ownerName} (${policy.ownerRole.displayName})',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        policy.ownerEmail,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (!canManage) ...[
                const StatusPill(
                  label: 'Only the Sheet Owner can change access',
                  color: AppTheme.danger,
                  icon: Icons.lock_outline_rounded,
                ),
                const SizedBox(height: 12),
              ],
              Text(
                'Access Permission',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              for (final mode in SheetAccessMode.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SmartCard(
                    padding: const EdgeInsets.all(12),
                    borderColor: _mode == mode
                        ? AppTheme.primary
                        : Theme.of(context).colorScheme.outlineVariant,
                    onTap: canManage
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _mode = mode);
                          }
                        : null,
                    child: Row(
                      children: [
                        Icon(
                          _mode == mode
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          color: _mode == mode
                              ? AppTheme.primary
                              : Theme.of(context).colorScheme.outline,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                mode.label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                mode.description,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_mode == SheetAccessMode.restricted) ...[
                const SizedBox(height: 6),
                TextField(
                  controller: _editorsCtrl,
                  enabled: canManage,
                  decoration: const InputDecoration(
                    labelText: 'Allowed Editor Emails (comma-separated)',
                    hintText: 'editor1@gmail.com, editor2@gmail.com',
                    prefixIcon: Icon(Icons.group_add_outlined),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text(
                  'Transfer Sheet Ownership',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                children: [
                  const SizedBox(height: 6),
                  TextField(
                    controller: _newOwnerNameCtrl,
                    enabled: canManage,
                    decoration: const InputDecoration(
                      labelText: 'New Owner Name',
                      hintText: 'Alex Kumar',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _newOwnerEmailCtrl,
                    enabled: canManage,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'New Owner Email',
                      hintText: 'alex@gmail.com',
                    ),
                  ),
                  const SizedBox(height: 8),
                  MobilePickerField(
                    label: 'New Owner Role',
                    valueText: _newOwnerRole.displayName,
                    prefixIcon: Icons.badge_outlined,
                    onTap: !canManage
                        ? null
                        : () async {
                            final picked = await showMobilePickerSheet<Role>(
                              context: context,
                              title: 'New Owner Role',
                              headerIcon: Icons.badge_outlined,
                              selectedValue: _newOwnerRole,
                              options: Role.values
                                  .map(
                                    (r) => MobilePickerOption<Role>(
                                      value: r,
                                      label: r.displayName,
                                    ),
                                  )
                                  .toList(),
                            );
                            if (picked != null && mounted) {
                              setState(() => _newOwnerRole = picked);
                            }
                          },
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: (!canManage || _isSaving)
                          ? null
                          : _transferOwnership,
                      icon: const Icon(Icons.swap_horiz_rounded),
                      label: const Text('Transfer Ownership'),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          _isSaving ? null : () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ),
                  if (canManage) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: _isSaving ? null : _saveAccess,
                        child: Text(_isSaving ? 'Saving...' : 'Save Access'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
