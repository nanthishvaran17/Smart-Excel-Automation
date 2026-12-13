import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/google_drive_picker_sheet.dart';
import 'setup_screen.dart';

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
              googleAcc != null ? googleAcc.email : 'Offline Mode',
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
                googleAcc != null ? 'Drive' : 'Connect',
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
            // Hero Quick Scan CTA (single clean title + single primary CTA)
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
              padding: const EdgeInsets.all(AppTheme.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Scan to Sheet',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      if (workspace.pendingSyncCount > 0)
                        StatusPill(
                          label: '${workspace.pendingSyncCount} Pending',
                          color: const Color(0xFFFDE68A),
                          icon: Icons.cloud_upload_outlined,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.t('start_scan_sub'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.white.withValues(alpha: 0.88),
                        ),
                  ),
                  const SizedBox(height: AppTheme.s16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.accent,
                        foregroundColor: Colors.white,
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

            // Active Excel & Google Sheet Conversion Card
            SmartCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: preview == null
                              ? null
                              : () => showExcelWorkbookPreviewSheet(
                                    context,
                                    preview,
                                  ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.table_chart_rounded,
                                  color: scheme.primary,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      preview?.fileName ?? 'No Sheet Selected',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          Theme.of(context).textTheme.titleMedium,
                                    ),
                                    if (preview != null)
                                      Text(
                                        '${preview.activeSheet} • ${preview.totalDataRows} rows • Tap to open',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            Theme.of(context).textTheme.bodySmall,
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (preview != null)
                        IconButton(
                          tooltip: 'Open & Edit Excel',
                          onPressed: () =>
                              showExcelWorkbookPreviewSheet(context, preview),
                          icon: const Icon(Icons.edit_note_rounded),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const SetupScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                          label: const Text(
                            'Change',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () =>
                              _showQuickCreateSheetDialog(context, ref),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text(
                            'New Excel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (preview != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          try {
                            await ref
                                .read(workspaceProvider.notifier)
                                .syncActiveWorkbookToGoogleDrive(
                                  convertToGoogleSheet: true,
                                );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                backgroundColor: AppTheme.accent,
                                content: Text(
                                  'Converted Excel to Google Sheet in Drive!',
                                ),
                              ),
                            );
                          } on GoogleAuthException catch (e) {
                            if (!context.mounted) return;
                            if (e.requiresScopeAuthorization) {
                              await showGoogleDrivePickerSheet(context, ref);
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: AppTheme.danger,
                                  content: Text(e.message),
                                ),
                              );
                            }
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: AppTheme.danger,
                                content: Text('$e'),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.add_to_drive_rounded, size: 18),
                        label: const Text('Convert to Google Sheet (Drive)'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s24),

            // Quick Scan Modes (Table, Form/Text, Quick Cell)
            Text(
              l10n.t('quick_actions'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppTheme.s8),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _QuickModeTile(
                    icon: Icons.grid_on_rounded,
                    label: l10n.t('mode_table'),
                    color: AppTheme.accent,
                    onTap: () => _openMode(ref, ScanMode.table),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  _QuickModeTile(
                    icon: Icons.article_outlined,
                    label: l10n.t('mode_document'),
                    color: AppTheme.primary,
                    onTap: () => _openMode(ref, ScanMode.document),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  _QuickModeTile(
                    icon: Icons.pin_rounded,
                    label: l10n.t('mode_single'),
                    color: const Color(0xFF7C3AED),
                    onTap: () => _openMode(ref, ScanMode.singleValue),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            // Single clean link to Sheets tab (avoids duplicating the full list on Home)
            SmartCard(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s16,
                vertical: 12,
              ),
              onTap: () {
                HapticFeedback.selectionClick();
                ref.read(navIndexProvider.notifier).setIndex(2);
              },
              child: Row(
                children: [
                  Icon(Icons.folder_copy_outlined, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'All Scanned Sheets (${workspace.sessions.length})',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          'View Excel files, entries & Drive sync',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openMode(WidgetRef ref, ScanMode mode) async {
    HapticFeedback.selectionClick();
    await ref.read(workspaceProvider.notifier).updateActiveMode(mode);
    ref.read(navIndexProvider.notifier).setIndex(1);
  }

  Future<void> _showQuickCreateSheetDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final titleCtrl = TextEditingController(
      text: ExcelService.defaultSheetBaseName(),
    );
    final tabCtrl = TextEditingController(text: 'Sheet1');
    final headersCtrl = TextEditingController(text: 'ID, Item, Amount, Date');

    final confirmed = await showMobileBottomSheet<bool>(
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
              Row(
                children: [
                  const Icon(Icons.add_box_outlined, color: AppTheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Create New Sheet',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Sheet Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: tabCtrl,
                decoration: const InputDecoration(labelText: 'Tab Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: headersCtrl,
                decoration: const InputDecoration(
                  labelText: 'Columns (comma separated)',
                ),
              ),
              const SizedBox(height: 16),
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
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Create Sheet'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed == true && context.mounted) {
      final headers = headersCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final preview = await ref
          .read(workspaceProvider.notifier)
          .createNewSheetWorkbook(
            title: titleCtrl.text.trim(),
            sheetName: tabCtrl.text.trim(),
            headers: headers,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text('Created "${preview.fileName}" ready for scanning!'),
          ),
        );
      }
    }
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
