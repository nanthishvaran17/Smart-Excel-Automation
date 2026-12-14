import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../domain/entities/document_packs.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/excel_power_sheets.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/google_drive_picker_sheet.dart';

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
            Text(
              googleAcc != null ? googleAcc.email : l10n.t('offline_mode'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.6),
                  ),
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
                size: 18,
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
            AppTheme.s12,
            AppTheme.s16,
            AppTheme.s24,
          ),
          children: [
            // Active Excel Workspace Card (clean primary focus on Home; Scan lives in the Scan tab)
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    scheme.primary,
                    Color.lerp(scheme.primary, Colors.black, 0.22) ??
                        scheme.primary,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.20),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.table_chart_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              preview?.fileName ?? 'No Excel File Yet',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              preview != null
                                  ? '${preview.activeSheet} • ${preview.totalDataRows} rows ready'
                                  : 'Create a sheet or open Scan tab anytime',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.86),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: Colors.white.withValues(alpha: 0.16),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _showSwitchExcelOptions(context, ref),
                        child: Text(l10n.t('switch_sheet')),
                      ),
                    ],
                  ),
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
                        color: const Color(0xFFFDE68A),
                        icon: Icons.cloud_upload_outlined,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  if (preview != null)
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.accent,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => showExcelWorkbookPreviewSheet(
                              context,
                              preview,
                            ),
                            icon: const Icon(Icons.edit_note_rounded, size: 19),
                            label: Text(
                              l10n.t('open_and_use'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.45),
                              ),
                            ),
                            onPressed: () => shareExcelWorkbookSheet(
                              context,
                              ref,
                              preview: preview,
                            ),
                            icon: const Icon(Icons.share_outlined, size: 18),
                            label: Text(
                              l10n.t('share_xlsx'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.accent,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () =>
                                _showQuickCreateSheetDialog(context, ref),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: Text(
                              l10n.t('create_sample_excel'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.45),
                            ),
                          ),
                          onPressed: () => _showSwitchExcelOptions(context, ref),
                          child: const Text('Import'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            // Calm 3-Step Guide Strip (explains the tabs clearly without duplicate Scan buttons)
            SmartCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.11),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.tips_and_updates_outlined,
                      color: AppTheme.accent,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '${l10n.t('step_1_scan')} (bottom Scan tab)  •  ${l10n.t('step_2_excel')}  •  ${l10n.t('step_3_share')}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s20),

            // One-Tap Starter Templates
            SectionHeader(
              title: l10n.t('document_packs'),
              trailing: TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _showImportPackDialog(context, ref),
                icon: const Icon(Icons.link_rounded, size: 16),
                label: Text(l10n.t('import_template_link')),
              ),
            ),
            const SizedBox(height: AppTheme.s8),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: DocumentPack.builtInPacks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (ctx, idx) {
                  final pack = DocumentPack.builtInPacks[idx];
                  return SizedBox(
                    width: 204,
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
                            content: Text(
                              'Ready: ${created.fileName} (${pack.headers.length} columns). Point camera to scan!',
                            ),
                            action: SnackBarAction(
                              label: l10n.t('nav_scan'),
                              onPressed: () =>
                                  ref.read(navIndexProvider.notifier).setIndex(1),
                            ),
                          ),
                        );
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pack.category.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              letterSpacing: 0.6,
                              fontWeight: FontWeight.w700,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            pack.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            pack.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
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
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Import Shareable Template'),
          content: TextField(
            controller: linkCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Paste smartexcel://pack?... link or JSON',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final pack = DocumentPack.tryParseShareableLink(linkCtrl.text);
                if (pack == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Invalid template link or JSON.'),
                    ),
                  );
                  return;
                }
                Navigator.pop(ctx);
                final preview = await ref
                    .read(workspaceProvider.notifier)
                    .createWorkbookFromDocumentPack(pack);
                if (context.mounted) {
                  await showExcelWorkbookPreviewSheet(context, preview);
                }
              },
              child: const Text('Import & Create'),
            ),
          ],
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
              'Choose Excel File',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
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
              leading: const Icon(Icons.upload_file_rounded),
              title: const Text('Upload Excel / CSV File'),
              subtitle: const Text('Pick a file from phone storage'),
              onTap: () {
                Navigator.pop(ctx);
                pickAndUploadExcelWorkbook(
                  context,
                  ref,
                  activateOnCurrentSession: true,
                );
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
              subtitle: const Text('Browse all saved files'),
              onTap: () {
                Navigator.pop(ctx);
                ref.read(navIndexProvider.notifier).setIndex(2);
              },
            ),
          ],
        ),
      ),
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
    }
  }
}
