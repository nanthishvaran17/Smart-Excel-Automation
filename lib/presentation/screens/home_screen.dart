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
          padding: const EdgeInsets.all(AppTheme.s16),
          children: [
            // Hero Quick Scan CTA (1. Scan -> 2. Excel -> 3. Use / Share)
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    scheme.primary,
                    Color.lerp(scheme.primary, Colors.black, 0.25) ??
                        scheme.primary,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.22),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.t('scan_to_excel'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      if (workspace.pendingSyncCount > 0)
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
                            label: '${workspace.pendingSyncCount} Pending',
                            color: const Color(0xFFFDE68A),
                            icon: Icons.cloud_upload_outlined,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _StepBadge(text: l10n.t('step_1_scan')),
                      const Icon(
                        Icons.arrow_forward_rounded,
                        size: 14,
                        color: Colors.white70,
                      ),
                      _StepBadge(text: l10n.t('step_2_excel')),
                      const Icon(
                        Icons.arrow_forward_rounded,
                        size: 14,
                        color: Colors.white70,
                      ),
                      _StepBadge(text: l10n.t('step_3_share')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.t('start_scan_sub'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.white.withValues(alpha: 0.90),
                        ),
                  ),
                  const SizedBox(height: AppTheme.s16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        ref.read(navIndexProvider.notifier).setIndex(1);
                      },
                      icon: const Icon(Icons.document_scanner_rounded),
                      label: Text(l10n.t('start_scan')),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            // Active Excel File Card (Use or Share in 1 tap)
            SmartCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: AppTheme.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.table_chart_rounded,
                          color: AppTheme.accent,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              preview?.fileName ?? 'No Excel File Yet',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              preview != null
                                  ? '${preview.activeSheet} • ${preview.totalDataRows} rows ready'
                                  : 'Tap New Excel or Scan to create one',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            _showSwitchExcelOptions(context, ref),
                        child: Text(l10n.t('switch_sheet')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (preview != null)
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: () => showExcelWorkbookPreviewSheet(
                              context,
                              preview,
                            ),
                            icon: const Icon(Icons.visibility_outlined, size: 18),
                            label: Text(
                              l10n.t('open_and_use'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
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
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: () =>
                            _showQuickCreateSheetDialog(context, ref),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(l10n.t('create_sample_excel')),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            // Clean 2-Tile Shortcuts
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _QuickModeTile(
                    icon: Icons.add_box_outlined,
                    label: l10n.t('new_excel'),
                    color: AppTheme.accent,
                    onTap: () => _showQuickCreateSheetDialog(context, ref),
                  ),
                  const SizedBox(width: 12),
                  _QuickModeTile(
                    icon: Icons.folder_copy_outlined,
                    label: '${l10n.t('saved_sheets')} (${workspace.sessions.length})',
                    color: scheme.primary,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ref.read(navIndexProvider.notifier).setIndex(2);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s24),

            // One-Tap Global Document Packs
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.t('document_packs'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () => _showImportPackDialog(context, ref),
                  icon: const Icon(Icons.link_rounded, size: 16),
                  label: Text(l10n.t('import_template_link')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 118,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: DocumentPack.builtInPacks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (ctx, idx) {
                  final pack = DocumentPack.builtInPacks[idx];
                  return SizedBox(
                    width: 210,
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
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  pack.category,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Icon(
                                Icons.bolt_rounded,
                                size: 16,
                                color: scheme.secondary,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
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

class _StepBadge extends StatelessWidget {
  final String text;

  const _StepBadge({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _QuickModeTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickModeTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: SmartCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 26),
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
