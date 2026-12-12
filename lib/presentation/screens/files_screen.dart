import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';

class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  int _tabIndex = 0; // 0 = Search & Proofs, 1 = Sessions & Excel

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ws = ref.watch(workspaceProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('files_title'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s8,
              AppTheme.s16,
              AppTheme.s8,
            ),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(
                    hintText: l10n.t('search_hint'),
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: AppTheme.s8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(
                      value: 0,
                      label: Text('Marks & Proof Images'),
                      icon: Icon(Icons.image_search_rounded),
                    ),
                    ButtonSegment(
                      value: 1,
                      label: Text('Sessions & Excel'),
                      icon: Icon(Icons.folder_copy_outlined),
                    ),
                  ],
                  selected: {_tabIndex},
                  onSelectionChanged: (v) => setState(() => _tabIndex = v.first),
                ),
              ],
            ),
          ),
          Expanded(
            child: _tabIndex == 0
                ? _SmartSearchResultsList(query: _query)
                : _SessionsAndExcelTab(sessions: ws.sessions),
          ),
        ],
      ),
    );
  }
}

class _SmartSearchResultsList extends ConsumerWidget {
  final String query;

  const _SmartSearchResultsList({required this.query});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final storage = ref.watch(storageRepositoryProvider);

    return FutureBuilder<List<ScanResult>>(
      future: storage.searchResults(query),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final results = snapshot.data!;
        if (results.isEmpty) {
          return const EmptyStateView(
            icon: Icons.manage_search_rounded,
            title: 'No Matching Records',
            subtitle:
                'Try searching by Register Number (24CS001) or student name.',
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(AppTheme.s16),
          itemCount: results.length,
          separatorBuilder: (_, __) => const SizedBox(height: AppTheme.s8),
          itemBuilder: (context, index) {
            final r = results[index];
            return Dismissible(
              key: ValueKey(r.id),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                decoration: BoxDecoration(
                  color: AppTheme.danger,
                  borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                ),
                child: const Icon(Icons.delete_outline, color: Colors.white),
              ),
              onDismissed: (_) async {
                await ref
                    .read(workspaceProvider.notifier)
                    .deleteResultAndUndo(r);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Removed ${r.registerNumber} mark'),
                    ),
                  );
                }
              },
              child: SmartCard(
                onTap: () => _showProofDialog(context, ref, r),
                child: Row(
                  children: [
                    _ProofThumbnail(path: r.croppedImagePath),
                    const SizedBox(width: AppTheme.s16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${r.registerNumber} • ${r.studentName}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              StatusPill(
                                label:
                                    'Col ${r.targetColumn} • ${(r.overallConfidence * 100).round()}%',
                                color: r.hasLowConfidenceDigits
                                    ? AppTheme.danger
                                    : AppTheme.accent,
                              ),
                              if (r.hasDualEntryMismatch)
                                StatusPill(
                                  label:
                                      'Dual Mismatch (${r.dualEntryOtherValue})',
                                  color: AppTheme.danger,
                                ),
                              if (r.hasTotalMismatch)
                                const StatusPill(
                                  label: 'Total Mismatch',
                                  color: AppTheme.warning,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Text(
                      r.confirmedValue,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            color: r.hasLowConfidenceDigits
                                ? AppTheme.danger
                                : AppTheme.primary,
                          ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showProofDialog(
    BuildContext context,
    WidgetRef ref,
    ScanResult result,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${result.registerNumber} • ${result.studentName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (result.croppedImagePath.isNotEmpty)
              FutureBuilder<Uint8List?>(
                future: ref
                    .read(imageProcessingServiceProvider)
                    .loadProofImage(result.croppedImagePath),
                builder: (context, snap) {
                  if (snap.hasData && snap.data != null) {
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(snap.data!, height: 140),
                    );
                  }
                  return const SizedBox(
                    height: 80,
                    child: Center(child: Text('Encrypted Proof Ready')),
                  );
                },
              )
            else
              const StatusPill(
                label: 'Sample / Table Proof Record',
                color: AppTheme.primary,
              ),
            const SizedBox(height: 12),
            Text('Confirmed Value: ${result.confirmedValue}'),
            Text('Excel Row: ${result.excelRowIndex ?? '-'} (Col ${result.targetColumn})'),
            Text('Confidence: ${(result.overallConfidence * 100).round()}%'),
            Text('AES-256 Encrypted Proof: ${result.isEncryptedProof ? 'Yes' : 'No'}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _ProofThumbnail extends ConsumerWidget {
  final String path;

  const _ProofThumbnail({required this.path});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    if (path.isEmpty) {
      return Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.receipt_long_rounded, color: scheme.primary),
      );
    }

    return FutureBuilder<Uint8List?>(
      future: ref.read(imageProcessingServiceProvider).loadProofImage(path),
      builder: (context, snap) {
        if (snap.hasData && snap.data != null) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              snap.data!,
              width: 54,
              height: 54,
              fit: BoxFit.cover,
            ),
          );
        }
        return Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.lock_outline_rounded),
        );
      },
    );
  }
}

class _SessionsAndExcelTab extends ConsumerWidget {
  final List<ScanSession> sessions;

  const _SessionsAndExcelTab({required this.sessions});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(workspaceProvider).excelPreview;

    return ListView(
      padding: const EdgeInsets.all(AppTheme.s16),
      children: [
        if (preview != null) ...[
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Active Workbook: ${preview.fileName}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  'Sheets: ${preview.sheetNames.join(', ')} • ${preview.registerToRowIndex.length} students',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: preview.headers
                      .map((h) => StatusPill(label: h, color: AppTheme.primary))
                      .toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),
        ],
        ...sessions.map(
          (s) => Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s8),
            child: SmartCard(
              onTap: () async {
                await ref.read(workspaceProvider.notifier).selectSession(s);
                ref.read(navIndexProvider.notifier).setIndex(1);
              },
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ProgressRing(
                  progress: s.progress,
                  centerText: '${s.scannedCount}',
                  size: 48,
                ),
                title: Text(s.title),
                subtitle: Text(
                  '${s.staffName} • Col ${s.targetColumn} • ${s.scannedCount}/${s.totalExpected}',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
