import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/shimmer_loader.dart';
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
              googleAcc != null
                  ? '${googleAcc.email} • Google Drive Ready'
                  : 'Offline Ready • Local .xlsx & Google Sheets',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.65),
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
                    : Icons.account_circle_outlined,
                size: 18,
                color: googleAcc != null ? AppTheme.accent : scheme.primary,
              ),
              label: Text(
                googleAcc != null ? 'Drive' : 'Google',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              onPressed: () => showGoogleDrivePickerSheet(context, ref),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(workspaceProvider.notifier).loadAll(),
        child: ListView(
          padding: const EdgeInsets.all(AppTheme.s16),
          children: [
            // Hero Quick Scan CTA
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    scheme.primary,
                    Color.lerp(scheme.primary, Colors.black, 0.28) ??
                        scheme.primary,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.28),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(AppTheme.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      const StatusPill(
                        label: 'AUTO SCAN TO SHEET',
                        color: Colors.white,
                        icon: Icons.bolt_rounded,
                      ),
                      if (workspace.pendingSyncCount > 0)
                        StatusPill(
                          label: '${workspace.pendingSyncCount} Queued',
                          color: const Color(0xFFFDE68A),
                          icon: Icons.cloud_upload_outlined,
                        ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s16),
                  Text(
                    l10n.t('start_scan'),
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          color: Colors.white,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.t('start_scan_sub'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.white.withValues(alpha: 0.88),
                        ),
                  ),
                  const SizedBox(height: AppTheme.s16),
                  Row(
                    children: [
                      Expanded(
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
                      const SizedBox(width: AppTheme.s8),
                      IconButton.filledTonal(
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.16),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(52, 52),
                        ),
                        tooltip: 'Choose Sheet & Columns',
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SetupScreen(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            // Active Destination Sheet Card
            SmartCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.table_chart_rounded, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          preview?.fileName ?? 'No Sheet Selected',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (preview != null)
                        TextButton.icon(
                          onPressed: () =>
                              showExcelWorkbookPreviewSheet(context, preview),
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          label: const Text('View'),
                        ),
                    ],
                  ),
                  if (preview != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Tab: ${preview.activeSheet} • ${preview.totalDataRows} rows • '
                      '${workspace.googleExcelConfig != null ? 'Synced with Google' : 'Local .xlsx'}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const SetupScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                          label: const Text(
                            'Switch Sheet',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          onPressed: () =>
                              _showQuickCreateSheetDialog(context, ref),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text(
                            'New Sheet',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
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
            const SizedBox(height: AppTheme.s24),

            // Recent Sheets & Sessions
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    l10n.t('recent_sessions'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SetupScreen()),
                    );
                  },
                  child: const Text('+ Setup'),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            if (workspace.isLoading)
              const ShimmerLoader(height: 92)
            else
              ...workspace.sessions.map(
                (s) => Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s8),
                  child: SmartCard(
                    onTap: () async {
                      await ref
                          .read(workspaceProvider.notifier)
                          .selectSession(s);
                      ref.read(navIndexProvider.notifier).setIndex(1);
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            const SizedBox(width: 8),
                            StatusPill(
                              label: s.mode.label,
                              color: AppTheme.primary,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppTheme.s8),
                        Row(
                          children: [
                            Icon(
                              Icons.table_view_rounded,
                              size: 16,
                              color: scheme.onSurface.withValues(alpha: 0.6),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${s.excelFilePath.split('/').last.split('\\').last} • ${s.sheetName} • ${s.scannedCount} scanned',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            StatusPill(
                              label: s.isSynced ? 'Synced' : 'Saved',
                              color: s.isSynced
                                  ? AppTheme.accent
                                  : AppTheme.primary,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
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
      text: 'Scan_Sheet_${DateTime.now().month}_${DateTime.now().day}',
    );
    final tabCtrl = TextEditingController(text: 'Sheet1');
    final headersCtrl = TextEditingController(text: 'ID, Item, Amount, Date');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create New Sheet'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Sheet / File Name'),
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
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Create'),
          ),
        ],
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
