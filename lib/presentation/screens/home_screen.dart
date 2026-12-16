import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../domain/entities/document_packs.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/excel_power_sheets.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/google_drive_picker_sheet.dart';
import '../widgets/pdf_studio_sheet.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final auth = ref.watch(authProvider);
    final workspace = ref.watch(workspaceProvider);
    final scheme = Theme.of(context).colorScheme;
    final googleAcc = workspace.googleAccount;
    final preview = workspace.excelPreview;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: AppTheme.s16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.t('greeting')} ${auth.user?.name ?? googleAcc?.displayName ?? 'User'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: googleAcc != null ? AppTheme.accent : scheme.outline,
                  ),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    googleAcc != null ? googleAcc.email : l10n.t('offline_mode'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.62),
                        ),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppTheme.s16),
            child: ActionChip(
              avatar: Icon(
                googleAcc != null
                    ? Icons.cloud_done_rounded
                    : Icons.add_to_drive_rounded,
                size: 17,
                color: googleAcc != null ? AppTheme.accent : scheme.primary,
              ),
              label: Text(
                googleAcc != null ? l10n.t('drive') : l10n.t('connect'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              onPressed: () async {
                final outcome = await showGoogleDrivePickerSheet(context, ref);
                if (outcome != null && context.mounted) {
                  await showExcelWorkbookPreviewSheet(context, outcome.preview);
                }
              },
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(workspaceProvider.notifier).loadAll(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s16,
            AppTheme.s8,
            AppTheme.s16,
            AppTheme.s24,
          ),
          children: [
            // 1. Two Primary 1-Tap Actions: Upload Excel & Scan Paper
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _PrimaryActionTile(
                      icon: Icons.upload_file_rounded,
                      color: scheme.primary,
                      title: l10n.t('upload_excel'),
                      subtitle: l10n.t('upload_excel_sub'),
                      filled: false,
                      onTap: () => pickAndUploadExcelWorkbook(
                        context,
                        ref,
                        activateOnCurrentSession: true,
                        openEditorOnSuccess: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _PrimaryActionTile(
                      icon: Icons.document_scanner_rounded,
                      color: AppTheme.accent,
                      title: l10n.t('scan_paper'),
                      subtitle: l10n.t('scan_paper_sub'),
                      filled: true,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref.read(navIndexProvider.notifier).setIndex(1);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            // 2. Clean Active Sheet Card (Always clear what sheet you're working in)
            SmartCard(
              borderColor: preview != null
                  ? scheme.primary.withValues(alpha: 0.25)
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (preview != null
                                  ? AppTheme.accent
                                  : scheme.primary)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          preview != null
                              ? Icons.table_chart_rounded
                              : Icons.note_add_outlined,
                          color:
                              preview != null ? AppTheme.accent : scheme.primary,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.t('active_sheet_label'),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.7,
                                color: scheme.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              preview != null
                                  ? (workspace.activeSession != null &&
                                          workspace.activeSession!
                                                  .excelFilePath ==
                                              preview.filePath &&
                                          workspace.activeSession!.title
                                              .trim()
                                              .isNotEmpty
                                      ? workspace.activeSession!.title
                                      : ExcelService.cleanDisplayTitle(
                                          preview.fileName,
                                        ))
                                  : l10n.t('app_name'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            Text(
                              preview != null
                                  ? '${preview.activeSheet} • ${preview.totalDataRows} rows • ${preview.headers.length} columns'
                                  : l10n.t('upload_or_create_hint'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (preview != null)
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          onPressed: () =>
                              _showSwitchExcelOptions(context, ref),
                          child: Text(l10n.t('switch_sheet')),
                        ),
                    ],
                  ),
                  if (preview != null && preview.headers.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final h in preview.headers
                            .where((e) => e.trim().isNotEmpty)
                            .take(4))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest
                                  .withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              h.trim(),
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                        if (preview.headers
                                .where((e) => e.trim().isNotEmpty)
                                .length >
                            4)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest
                                  .withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '+${preview.headers.where((e) => e.trim().isNotEmpty).length - 4}',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (workspace.pendingSyncCount > 0) ...[
                    const SizedBox(height: 10),
                    GestureDetector(
                      onTap: () async {
                        final res = await ref
                            .read(workspaceProvider.notifier)
                            .processPendingSyncQueue();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Synced ${res.pushed} queued items • ${res.pending} pending',
                            ),
                          ),
                        );
                      },
                      child: StatusPill(
                        label: '${workspace.pendingSyncCount} Pending Sync',
                        color: AppTheme.warning,
                        icon: Icons.cloud_upload_outlined,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  if (preview != null)
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () => showExcelWorkbookPreviewSheet(
                              context,
                              preview,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.edit_note_rounded, size: 19),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      l10n.t('open_sheet'),
                                      maxLines: 1,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () => shareExcelWorkbookSheet(
                              context,
                              ref,
                              preview: preview,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.share_outlined, size: 18),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      l10n.t('share_xlsx'),
                                      maxLines: 1,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () =>
                                _showQuickCreateSheetDialog(context, ref),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.add_rounded, size: 19),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      l10n.t('create_sample_excel'),
                                      maxLines: 1,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () => pickAndUploadExcelWorkbook(
                              context,
                              ref,
                              activateOnCurrentSession: true,
                              openEditorOnSuccess: true,
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.upload_file_rounded, size: 18),
                                SizedBox(width: 6),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('Upload', maxLines: 1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s12),

            // 3. Compact 1-Row Quick Shortcuts (New Sheet & All Saved Sheets)
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
                    onPressed: () => _showQuickCreateSheetDialog(context, ref),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.add_box_outlined, size: 18),
                        const SizedBox(width: 6),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              l10n.t('new_blank_sheet'),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      ref.read(navIndexProvider.notifier).setIndex(2);
                    },
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.folder_copy_outlined, size: 18),
                        const SizedBox(width: 6),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${l10n.t('saved_sheets')} (${workspace.sessions.length})',
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s12),

            // 3b. Interactive PDF Viewer & Two-Way Excel ↔ PDF Converter
            SmartCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              onTap: () => showPdfConverterStudio(
                context,
                ref,
                initialPreview: preview,
                initialTab: preview != null ? 0 : 1,
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.picture_as_pdf_rounded,
                      color: AppTheme.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'PDF Viewer & Excel ↔ PDF Converter',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          'Preview A4/Landscape PDF, export all tabs, or convert any PDF to Excel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right_rounded, size: 20),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s20),

            // 4. Ready-Made Templates (1-Tap Starter Sheets)
            SectionHeader(
              title: l10n.t('document_packs'),
              trailing: IconButton(
                tooltip: l10n.t('import_template_link'),
                visualDensity: VisualDensity.compact,
                onPressed: () => _showImportPackDialog(context, ref),
                icon: const Icon(Icons.link_rounded, size: 20),
              ),
            ),
            const SizedBox(height: AppTheme.s8),
            SizedBox(
              height: 126,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: DocumentPack.builtInPacks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (ctx, idx) {
                  final pack = DocumentPack.builtInPacks[idx];
                  return SizedBox(
                    width: 206,
                    child: SmartCard(
                      padding: const EdgeInsets.all(12),
                      onTap: () async {
                        HapticFeedback.selectionClick();
                        final created = await ref
                            .read(workspaceProvider.notifier)
                            .createWorkbookFromDocumentPack(pack);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: AppTheme.accent,
                            content: Text(
                              'Created ${ExcelService.cleanDisplayTitle(created.fileName)} (${pack.headers.length} columns)',
                            ),
                          ),
                        );
                        await showExcelWorkbookPreviewSheet(context, created);
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          scheme.primary.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      pack.category.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        letterSpacing: 0.5,
                                        fontWeight: FontWeight.w800,
                                        color: scheme.primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${pack.headers.length} cols',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            pack.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Expanded(
                            child: Text(
                              pack.subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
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
      ),
    );
  }

  Future<void> _showImportPackDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final linkCtrl = TextEditingController();
    var opening = false;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            title: const Text('Open Shared Sheet or Template'),
            content: TextField(
              controller: linkCtrl,
              enabled: !opening,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Paste smartexcel://sheet?... or Google Sheet link',
              ),
            ),
            actions: [
              TextButton(
                onPressed: opening ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: opening
                    ? null
                    : () async {
                        setS(() => opening = true);
                        try {
                          final preview = await ref
                              .read(workspaceProvider.notifier)
                              .openSharedLink(linkCtrl.text);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            await showExcelWorkbookPreviewSheet(
                              context,
                              preview,
                            );
                          }
                        } catch (e) {
                          if (ctx.mounted) setS(() => opening = false);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: AppTheme.danger,
                                content: Text('$e'),
                              ),
                            );
                          }
                        }
                      },
                child: Text(opening ? 'Opening...' : 'Open Link'),
              ),
            ],
          ),
        ),
      );
    } finally {
      linkCtrl.dispose();
    }
  }

  Future<void> _showSwitchExcelOptions(
    BuildContext context,
    WidgetRef ref,
  ) async {
    await showMobileBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final ws = ref.read(workspaceProvider);
        return SingleChildScrollView(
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
                'Choose Excel File',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              SavedSheetsQuickPickerList(
                sessions: ws.sessions,
                activeSessionId: ws.activeSession?.id,
                onSelect: (s) async {
                  Navigator.pop(ctx);
                  await ref.read(workspaceProvider.notifier).selectSession(s);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.upload_file_rounded, color: AppTheme.primary),
                title: const Text('Upload Any File (Excel, PDF, PPT, TXT, Image)'),
                subtitle: const Text(
                  'Pick 1 or multiple files at once • auto-convert to Excel',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  pickAndUploadExcelWorkbook(
                    context,
                    ref,
                    activateOnCurrentSession: true,
                    openEditorOnSuccess: true,
                  );
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.add_rounded, color: AppTheme.accent),
                title: const Text('Create New Blank Excel'),
                subtitle: const Text('Start a fresh file or pick a template'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showQuickCreateSheetDialog(context, ref);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.add_to_drive_rounded),
                title: const Text('Connect Google Drive Sheet'),
                subtitle: const Text('Open or sync from Google Drive'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final outcome = await showGoogleDrivePickerSheet(context, ref);
                  if (outcome != null && context.mounted) {
                    await showExcelWorkbookPreviewSheet(context, outcome.preview);
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_open_rounded),
                title: const Text('All Saved Sheets'),
                subtitle: const Text('Browse, search & organize all saved files'),
                onTap: () {
                  Navigator.pop(ctx);
                  ref.read(navIndexProvider.notifier).setIndex(2);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showQuickCreateSheetDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final preview = await showCreateNewSheetBottomSheet(context, ref);
    if (preview != null && context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text('Created "${preview.fileName}" ready for scanning!'),
        ),
      );
      await showExcelWorkbookPreviewSheet(context, preview);
    }
  }
}

class _PrimaryActionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool filled;
  final VoidCallback onTap;

  const _PrimaryActionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.filled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = filled
        ? (isDark ? AppTheme.adaptForDark(color) : color)
        : scheme.surface;
    final border = filled
        ? bg
        : (isDark
            ? scheme.outlineVariant.withValues(alpha: 0.85)
            : color.withValues(alpha: 0.35));
    final fg = filled ? AppTheme.contrastInkOn(bg) : scheme.onSurface;
    final subFg = filled
        ? fg.withValues(alpha: 0.84)
        : scheme.onSurfaceVariant;
    final tileIconBg = filled
        ? fg.withValues(alpha: 0.18)
        : (isDark
            ? AppTheme.adaptForDark(color).withValues(alpha: 0.16)
            : color.withValues(alpha: 0.12));
    final tileIconFg =
        filled ? fg : (isDark ? AppTheme.adaptForDark(color) : color);

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border, width: filled ? 0 : 1.2),
        boxShadow: filled
            ? [
                BoxShadow(
                  color: bg.withValues(alpha: isDark ? 0.14 : 0.22),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: tileIconBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    icon,
                    color: tileIconFg,
                    size: 22,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: fg,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: subFg,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
