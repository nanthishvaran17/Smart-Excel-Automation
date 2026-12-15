import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';

const List<String> kSheetCategories = [
  'Bills',
  'Attendance',
  'Marks',
  'Inventory',
  'Personal',
];

Future<void> showEditScanEntryDialog(
  BuildContext context,
  WidgetRef ref,
  ScanResult result,
) async {
  final l10n = AppLocalizations.of(context);
  final keyCtrl = TextEditingController(text: result.rowKey);
  final labelCtrl = TextEditingController(text: result.rowLabel);
  final valCtrl = TextEditingController(text: result.confirmedValue);
  try {
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.t('edit_entry_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: keyCtrl,
                decoration: InputDecoration(
                  labelText: l10n.t('entry_id_label'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: labelCtrl,
                decoration: InputDecoration(
                  labelText: l10n.t('entry_desc_label'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: valCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: l10n.t('entry_value_label'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.t('save')),
          ),
        ],
      ),
    );
    if (saved == true && context.mounted) {
      await ref.read(workspaceProvider.notifier).updateScanResultEntry(
            result,
            newValue: valCtrl.text,
            newRowKey: keyCtrl.text,
            newRowLabel: labelCtrl.text,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text(l10n.t('entry_updated_msg')),
          ),
        );
      }
    }
  } finally {
    keyCtrl.dispose();
    labelCtrl.dispose();
    valCtrl.dispose();
  }
}

Future<String?> showEditTitleDialog(
  BuildContext context, {
  required String dialogTitle,
  required String fieldLabel,
  required String initialText,
  String hintText = 'e.g. Monthly_Sales_2026',
  String cancelLabel = 'Cancel',
  String saveLabel = 'Save',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _EditTitleAlertDialog(
      dialogTitle: dialogTitle,
      fieldLabel: fieldLabel,
      initialText: initialText,
      hintText: hintText,
      cancelLabel: cancelLabel,
      saveLabel: saveLabel,
    ),
  );
}

class _EditTitleAlertDialog extends StatefulWidget {
  final String dialogTitle;
  final String fieldLabel;
  final String initialText;
  final String hintText;
  final String cancelLabel;
  final String saveLabel;

  const _EditTitleAlertDialog({
    required this.dialogTitle,
    required this.fieldLabel,
    required this.initialText,
    required this.hintText,
    required this.cancelLabel,
    required this.saveLabel,
  });

  @override
  State<_EditTitleAlertDialog> createState() => _EditTitleAlertDialogState();
}

class _EditTitleAlertDialogState extends State<_EditTitleAlertDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.dialogTitle),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => Navigator.pop(context, _ctrl.text.trim()),
        decoration: InputDecoration(
          labelText: widget.fieldLabel,
          hintText: widget.hintText,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: Text(widget.saveLabel),
        ),
      ],
    );
  }
}

Future<void> showRenameSessionDialog(
  BuildContext context,
  WidgetRef ref,
  ScanSession session,
) async {
  final l10n = AppLocalizations.of(context);
  final nextName = await showEditTitleDialog(
    context,
    dialogTitle: l10n.t('rename_sheet'),
    fieldLabel: l10n.t('sheet_name_label'),
    initialText: session.title,
    cancelLabel: l10n.t('cancel'),
    saveLabel: l10n.t('save'),
  );
  if (nextName != null && nextName.isNotEmpty) {
    await ref.read(workspaceProvider.notifier).renameSession(session, nextName);
  }
}

Future<void> showCategoryPickerSheet(
  BuildContext context,
  WidgetRef ref,
  ScanSession session,
) async {
  final l10n = AppLocalizations.of(context);
  await showMobileBottomSheet<void>(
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
          Text(
            l10n.t('choose_category'),
            style: Theme.of(ctx).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text(l10n.t('none_category')),
                selected: session.category.isEmpty,
                onSelected: (_) async {
                  Navigator.pop(ctx);
                  await ref
                      .read(workspaceProvider.notifier)
                      .updateSessionCategory(session, '');
                },
              ),
              for (final cat in kSheetCategories)
                ChoiceChip(
                  label: Text(cat),
                  selected: session.category == cat,
                  onSelected: (_) async {
                    Navigator.pop(ctx);
                    await ref
                        .read(workspaceProvider.notifier)
                        .updateSessionCategory(session, cat);
                  },
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

Future<void> showTrashedSheetsModal(
  BuildContext context,
  WidgetRef ref,
) async {
  await showMobileBottomSheet<void>(
    context: context,
    builder: (ctx) => Consumer(
      builder: (ctx, sheetRef, _) {
        final l10n = AppLocalizations.of(ctx);
        final trashed = sheetRef.watch(workspaceProvider).trashedSessions;
        final scheme = Theme.of(ctx).colorScheme;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
          ),
          child: Padding(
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
                    const Icon(Icons.delete_sweep_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.t('trash_title'),
                            style: Theme.of(ctx).textTheme.titleLarge,
                          ),
                          Text(
                            l10n.t('trash_retention_hint'),
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (trashed.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        l10n.t('trash_empty'),
                        style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurface.withValues(alpha: 0.6),
                            ),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: trashed.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, index) {
                        final s = trashed[index];
                        final deletedAt = s.deletedAt ?? DateTime.now();
                        final daysLeft =
                            (7 - DateTime.now().difference(deletedAt).inDays)
                                .clamp(0, 7);
                        return SmartCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(ctx).textTheme.titleSmall,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${s.sheetName} • $daysLeft d left',
                                      style: Theme.of(ctx).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () async {
                                  HapticFeedback.selectionClick();
                                  await sheetRef
                                      .read(workspaceProvider.notifier)
                                      .restoreSessionFromTrash(s.id);
                                },
                                child: Text(l10n.t('restore')),
                              ),
                              IconButton(
                                tooltip: l10n.t('delete_forever'),
                                onPressed: () async {
                                  HapticFeedback.mediumImpact();
                                  await sheetRef
                                      .read(workspaceProvider.notifier)
                                      .permanentlyDeleteSession(s);
                                },
                                icon: const Icon(
                                  Icons.delete_forever_rounded,
                                  color: AppTheme.danger,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
