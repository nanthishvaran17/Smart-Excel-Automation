import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/excel_power_sheets.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/files_trash_sheet.dart';
import '../widgets/google_drive_picker_sheet.dart';
import '../widgets/sheet_access_dialog.dart';

enum EntryReviewFilter {
  all('All'),
  needsReview('Needs Review'),
  verified('Verified');

  final String label;
  const EntryReviewFilter(this.label);
}

enum EntrySortOption {
  latest('Latest Scanned'),
  keyAsc('ID / Key (A–Z)'),
  highestValue('Highest Value'),
  lowestConfidence('Lowest Confidence');

  final String label;
  const EntrySortOption(this.label);
}

class EntriesFilterState {
  final EntryReviewFilter reviewFilter;
  final String? columnFilter;
  final bool withProofOnly;
  final bool encryptedOnly;
  final EntrySortOption sortOption;

  const EntriesFilterState({
    this.reviewFilter = EntryReviewFilter.all,
    this.columnFilter,
    this.withProofOnly = false,
    this.encryptedOnly = false,
    this.sortOption = EntrySortOption.latest,
  });

  static const empty = EntriesFilterState();

  int get activeCount {
    var count = 0;
    if (reviewFilter != EntryReviewFilter.all) count++;
    if (columnFilter != null) count++;
    if (withProofOnly) count++;
    if (encryptedOnly) count++;
    if (sortOption != EntrySortOption.latest) count++;
    return count;
  }

  EntriesFilterState copyWith({
    EntryReviewFilter? reviewFilter,
    String? columnFilter,
    bool clearColumnFilter = false,
    bool? withProofOnly,
    bool? encryptedOnly,
    EntrySortOption? sortOption,
  }) {
    return EntriesFilterState(
      reviewFilter: reviewFilter ?? this.reviewFilter,
      columnFilter:
          clearColumnFilter ? null : (columnFilter ?? this.columnFilter),
      withProofOnly: withProofOnly ?? this.withProofOnly,
      encryptedOnly: encryptedOnly ?? this.encryptedOnly,
      sortOption: sortOption ?? this.sortOption,
    );
  }
}

enum SessionModeFilter {
  all('All'),
  table('Table'),
  document('Form / Text'),
  singleValue('Quick Cell');

  final String label;
  const SessionModeFilter(this.label);
}

enum SessionSyncFilter {
  all('All'),
  synced('Synced'),
  offlineSaved('Saved Locally');

  final String label;
  const SessionSyncFilter(this.label);
}

enum SessionSortOption {
  latestUpdated('Latest Updated'),
  mostScanned('Most Entries'),
  titleAsc('Title (A–Z)');

  final String label;
  const SessionSortOption(this.label);
}

class SessionsFilterState {
  final SessionModeFilter modeFilter;
  final SessionSyncFilter syncFilter;
  final SessionSortOption sortOption;

  const SessionsFilterState({
    this.modeFilter = SessionModeFilter.all,
    this.syncFilter = SessionSyncFilter.all,
    this.sortOption = SessionSortOption.latestUpdated,
  });

  static const empty = SessionsFilterState();

  int get activeCount {
    var count = 0;
    if (modeFilter != SessionModeFilter.all) count++;
    if (syncFilter != SessionSyncFilter.all) count++;
    if (sortOption != SessionSortOption.latestUpdated) count++;
    return count;
  }

  SessionsFilterState copyWith({
    SessionModeFilter? modeFilter,
    SessionSyncFilter? syncFilter,
    SessionSortOption? sortOption,
  }) {
    return SessionsFilterState(
      modeFilter: modeFilter ?? this.modeFilter,
      syncFilter: syncFilter ?? this.syncFilter,
      sortOption: sortOption ?? this.sortOption,
    );
  }
}

List<ScanResult> applyEntriesFilter(
  List<ScanResult> input,
  EntriesFilterState filter,
) {
  final filtered = input.where((r) {
    switch (filter.reviewFilter) {
      case EntryReviewFilter.all:
        break;
      case EntryReviewFilter.needsReview:
        if (!r.hasLowConfidenceDigits && r.overallConfidence >= 0.78) {
          return false;
        }
      case EntryReviewFilter.verified:
        if (r.hasLowConfidenceDigits || r.overallConfidence < 0.78) {
          return false;
        }
    }

    if (filter.columnFilter != null &&
        r.targetColumn.toUpperCase() != filter.columnFilter!.toUpperCase()) {
      return false;
    }
    if (filter.withProofOnly && r.croppedImagePath.trim().isEmpty) {
      return false;
    }
    if (filter.encryptedOnly && !r.isEncryptedProof) {
      return false;
    }
    return true;
  }).toList();

  filtered.sort((a, b) {
    switch (filter.sortOption) {
      case EntrySortOption.latest:
        return b.scannedAt.compareTo(a.scannedAt);
      case EntrySortOption.keyAsc:
        return a.rowKey.compareTo(b.rowKey);
      case EntrySortOption.highestValue:
        final av = a.numericValue ?? -double.infinity;
        final bv = b.numericValue ?? -double.infinity;
        return bv.compareTo(av);
      case EntrySortOption.lowestConfidence:
        return a.overallConfidence.compareTo(b.overallConfidence);
    }
  });

  return filtered;
}

List<ScanSession> applySessionsFilter(
  List<ScanSession> input,
  SessionsFilterState filter,
  String query,
) {
  final q = query.trim().toLowerCase();
  final filtered = input.where((s) {
    if (q.isNotEmpty) {
      final matches = s.title.toLowerCase().contains(q) ||
          s.ownerName.toLowerCase().contains(q) ||
          s.excelFilePath.toLowerCase().contains(q) ||
          s.sheetName.toLowerCase().contains(q);
      if (!matches) return false;
    }

    switch (filter.modeFilter) {
      case SessionModeFilter.all:
        break;
      case SessionModeFilter.table:
        if (s.mode != ScanMode.table) return false;
      case SessionModeFilter.document:
        if (s.mode != ScanMode.document) return false;
      case SessionModeFilter.singleValue:
        if (s.mode != ScanMode.singleValue) return false;
    }

    switch (filter.syncFilter) {
      case SessionSyncFilter.all:
        break;
      case SessionSyncFilter.synced:
        if (!s.isSynced) return false;
      case SessionSyncFilter.offlineSaved:
        if (s.isSynced) return false;
    }
    return true;
  }).toList();

  filtered.sort((a, b) {
    switch (filter.sortOption) {
      case SessionSortOption.latestUpdated:
        return b.updatedAt.compareTo(a.updatedAt);
      case SessionSortOption.mostScanned:
        return b.scannedCount.compareTo(a.scannedCount);
      case SessionSortOption.titleAsc:
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    }
  });

  return filtered;
}

class FilesScreen extends ConsumerStatefulWidget {
  final int initialTab;

  const FilesScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  late int _tabIndex = widget.initialTab.clamp(0, 1); // 0 = Scanned Entries, 1 = Workbooks
  EntriesFilterState _entriesFilter = EntriesFilterState.empty;
  SessionsFilterState _sessionsFilter = SessionsFilterState.empty;
  String? _selectedCategoryFilter; // null = All, '__pinned__' = Pinned, else category name
  int _reloadTick = 0;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  int get _activeFilterCount => _tabIndex == 0
      ? _entriesFilter.activeCount
      : _sessionsFilter.activeCount;

  Future<void> _openFilterDrawer() async {
    if (_tabIndex == 0) {
      await _openEntriesFilterDrawer();
    } else {
      await _openSessionsFilterDrawer();
    }
  }

  Future<void> _openEntriesFilterDrawer() async {
    final storage = ref.read(storageRepositoryProvider);
    final allResults = await storage.searchResults(_query);
    if (!mounted) return;

    final availableCols = {
      for (final r in allResults) r.targetColumn.toUpperCase(),
    }.toList()
      ..sort();

    var draft = _entriesFilter;
    final applied = await showMobileBottomSheet<EntriesFilterState>(
      context: context,
      builder: (drawerCtx) {
        final l10n = AppLocalizations.of(drawerCtx);
        final scheme = Theme.of(drawerCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDrawerState) {
            final matchCount = applyEntriesFilter(allResults, draft).length;

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    AppTheme.s8,
                    AppTheme.s8,
                    AppTheme.s8,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.tune_rounded,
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
                              l10n.t('filter_options'),
                              style: Theme.of(ctx).textTheme.titleLarge,
                            ),
                            Text(
                              '$matchCount of ${allResults.length} entries matching',
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (draft.activeCount > 0)
                        TextButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setDrawerState(
                              () => draft = EntriesFilterState.empty,
                            );
                          },
                          child: Text(l10n.t('reset')),
                        ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AppTheme.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _DrawerSectionLabel(
                          icon: Icons.verified_outlined,
                          title: 'OCR Confidence Status',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: EntryReviewFilter.values.map((f) {
                            return ChoiceChip(
                              label: Text(f.label),
                              selected: draft.reviewFilter == f,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(reviewFilter: f),
                                );
                              },
                            );
                          }).toList(),
                        ),
                        if (availableCols.isNotEmpty) ...[
                          const SizedBox(height: AppTheme.s16),
                          const _DrawerSectionLabel(
                            icon: Icons.view_column_outlined,
                            title: 'Target Sheet Column',
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ChoiceChip(
                                label: const Text('All Columns'),
                                selected: draft.columnFilter == null,
                                onSelected: (_) {
                                  HapticFeedback.selectionClick();
                                  setDrawerState(
                                    () => draft = draft.copyWith(
                                      clearColumnFilter: true,
                                    ),
                                  );
                                },
                              ),
                              ...availableCols.map((col) {
                                final selected = draft.columnFilter == col;
                                return ChoiceChip(
                                  label: Text('Col $col'),
                                  selected: selected,
                                  onSelected: (_) {
                                    HapticFeedback.selectionClick();
                                    setDrawerState(
                                      () => draft = draft.copyWith(
                                        columnFilter: selected ? null : col,
                                        clearColumnFilter: selected,
                                      ),
                                    );
                                  },
                                );
                              }),
                            ],
                          ),
                        ],
                        const SizedBox(height: AppTheme.s16),
                        const _DrawerSectionLabel(
                          icon: Icons.photo_camera_back_outlined,
                          title: 'Proof & Security',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilterChip(
                              avatar: const Icon(Icons.image_outlined, size: 16),
                              label: const Text('Has Proof Image'),
                              selected: draft.withProofOnly,
                              onSelected: (v) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(withProofOnly: v),
                                );
                              },
                            ),
                            FilterChip(
                              avatar: const Icon(Icons.lock_outline, size: 16),
                              label: const Text('AES-256 Encrypted'),
                              selected: draft.encryptedOnly,
                              onSelected: (v) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(encryptedOnly: v),
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: AppTheme.s16),
                        const _DrawerSectionLabel(
                          icon: Icons.sort_rounded,
                          title: 'Sort Entries By',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: EntrySortOption.values.map((s) {
                            return ChoiceChip(
                              label: Text(s.label),
                              selected: draft.sortOption == s,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(sortOption: s),
                                );
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    12,
                    AppTheme.s16,
                    AppTheme.s16,
                  ),
                  child: Row(
                    children: [
                      if (draft.activeCount > 0) ...[
                        OutlinedButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            Navigator.of(ctx).pop(EntriesFilterState.empty);
                          },
                          child: Text(l10n.t('clear_all')),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            HapticFeedback.mediumImpact();
                            Navigator.of(ctx).pop(draft);
                          },
                          icon: const Icon(Icons.check_rounded),
                          label: Text(
                            '${l10n.t('apply_filters')} ($matchCount)',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              ),
            );
          },
        );
      },
    );

    if (applied != null && mounted) {
      setState(() => _entriesFilter = applied);
    }
  }

  Future<void> _openSessionsFilterDrawer() async {
    final sessions = ref.read(workspaceProvider).sessions;
    var draft = _sessionsFilter;
    final applied = await showMobileBottomSheet<SessionsFilterState>(
      context: context,
      builder: (drawerCtx) {
        final l10n = AppLocalizations.of(drawerCtx);
        final scheme = Theme.of(drawerCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDrawerState) {
            final matchCount =
                applySessionsFilter(sessions, draft, _query).length;

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    AppTheme.s8,
                    AppTheme.s8,
                    AppTheme.s8,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.tune_rounded,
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
                              'Filter & Sort Sheets',
                              style: Theme.of(ctx).textTheme.titleLarge,
                            ),
                            Text(
                              '$matchCount of ${sessions.length} sheets matching',
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (draft.activeCount > 0)
                        TextButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setDrawerState(
                              () => draft = SessionsFilterState.empty,
                            );
                          },
                          child: Text(l10n.t('reset')),
                        ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AppTheme.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _DrawerSectionLabel(
                          icon: Icons.document_scanner_outlined,
                          title: 'Scan Mode',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: SessionModeFilter.values.map((m) {
                            return ChoiceChip(
                              label: Text(m.label),
                              selected: draft.modeFilter == m,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(modeFilter: m),
                                );
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: AppTheme.s16),
                        const _DrawerSectionLabel(
                          icon: Icons.cloud_done_outlined,
                          title: 'Sync Status',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: SessionSyncFilter.values.map((s) {
                            return ChoiceChip(
                              label: Text(s.label),
                              selected: draft.syncFilter == s,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(syncFilter: s),
                                );
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: AppTheme.s16),
                        const _DrawerSectionLabel(
                          icon: Icons.sort_rounded,
                          title: 'Sort Sheets By',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: SessionSortOption.values.map((s) {
                            return ChoiceChip(
                              label: Text(s.label),
                              selected: draft.sortOption == s,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(sortOption: s),
                                );
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    12,
                    AppTheme.s16,
                    AppTheme.s16,
                  ),
                  child: Row(
                    children: [
                      if (draft.activeCount > 0) ...[
                        OutlinedButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            Navigator.of(ctx).pop(SessionsFilterState.empty);
                          },
                          child: Text(l10n.t('clear_all')),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            HapticFeedback.mediumImpact();
                            Navigator.of(ctx).pop(draft);
                          },
                          icon: const Icon(Icons.check_rounded),
                          label: Text(
                            '${l10n.t('apply_filters')} ($matchCount)',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              ),
            );
          },
        );
      },
    );

    if (applied != null && mounted) {
      setState(() => _sessionsFilter = applied);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ws = ref.watch(workspaceProvider);
    final scheme = Theme.of(context).colorScheme;
    final activeCount = _activeFilterCount;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('files_title')),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s4,
              AppTheme.s16,
              AppTheme.s8,
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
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
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Badge(
                      isLabelVisible: activeCount > 0,
                      label: Text('$activeCount'),
                      child: IconButton.filledTonal(
                        key: const ValueKey('files_filter_button'),
                        tooltip: l10n.t('filter_options'),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(50, 50),
                          backgroundColor: activeCount > 0
                              ? scheme.primary.withValues(alpha: 0.16)
                              : null,
                        ),
                        onPressed: _openFilterDrawer,
                        icon: Icon(
                          Icons.tune_rounded,
                          color: activeCount > 0 ? scheme.primary : null,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s8),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: 1,
                        label: Text(
                          l10n.t('workbooks_tab'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: const Icon(Icons.table_chart_outlined),
                      ),
                      ButtonSegment(
                        value: 0,
                        label: Text(
                          l10n.t('entries_tab'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: const Icon(Icons.receipt_long_outlined),
                      ),
                    ],
                    selected: {_tabIndex},
                    onSelectionChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _tabIndex = v.first);
                    },
                  ),
                ),
                if (ws.excelPreview != null && _tabIndex == 0) ...[
                  const SizedBox(height: 8),
                  Material(
                    color: scheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => showExcelWorkbookPreviewSheet(
                        context,
                        ws.excelPreview!,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.table_chart_rounded,
                              color: AppTheme.accent,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${ExcelService.cleanDisplayTitle(ws.excelPreview!.fileName)} • ${ws.excelPreview!.activeSheet} (${ws.excelPreview!.totalDataRows} rows)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Open Sheet',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                if (activeCount > 0) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$activeCount filter${activeCount > 1 ? 's' : ''} applied',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            if (_tabIndex == 0) {
                              _entriesFilter = EntriesFilterState.empty;
                            } else {
                              _sessionsFilter = SessionsFilterState.empty;
                            }
                          });
                        },
                        icon: const Icon(Icons.close_rounded, size: 16),
                        label: Text(l10n.t('clear_all')),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: _tabIndex == 0
                ? _ScannedEntriesList(
                    query: _query,
                    filter: _entriesFilter,
                    reloadTick: _reloadTick,
                    onResetFilters: () => setState(() {
                      _query = '';
                      _searchCtrl.clear();
                      _entriesFilter = EntriesFilterState.empty;
                    }),
                    onMutated: () => setState(() => _reloadTick++),
                  )
                : _SheetsAndDriveTab(
                    sessions: ws.sessions,
                    query: _query,
                    filter: _sessionsFilter,
                    selectedCategory: _selectedCategoryFilter,
                    onCategoryChanged: (cat) =>
                        setState(() => _selectedCategoryFilter = cat),
                    onResetFilters: () => setState(() {
                      _query = '';
                      _searchCtrl.clear();
                      _sessionsFilter = SessionsFilterState.empty;
                      _selectedCategoryFilter = null;
                    }),
                  ),
          ),
        ],
      ),
    );
  }
}

class _DrawerSectionLabel extends StatelessWidget {
  final IconData icon;
  final String title;

  const _DrawerSectionLabel({
    required this.icon,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 17, color: scheme.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface.withValues(alpha: 0.85),
                ),
          ),
        ),
      ],
    );
  }
}

class _ProofImageCache {
  static final Map<String, Uint8List?> _cache = {};

  static Future<Uint8List?> load(
    String path,
    Future<Uint8List?> Function(String path) loader,
  ) async {
    if (path.isEmpty) return null;
    if (_cache.containsKey(path)) return _cache[path];
    final bytes = await loader(path);
    if (_cache.length >= 80) {
      _cache.remove(_cache.keys.first);
    }
    _cache[path] = bytes;
    return bytes;
  }

  static Uint8List? peek(String path) => _cache[path];
}

class _ScannedEntriesList extends ConsumerStatefulWidget {
  final String query;
  final EntriesFilterState filter;
  final int reloadTick;
  final VoidCallback onResetFilters;
  final VoidCallback onMutated;

  const _ScannedEntriesList({
    required this.query,
    required this.filter,
    required this.reloadTick,
    required this.onResetFilters,
    required this.onMutated,
  });

  @override
  ConsumerState<_ScannedEntriesList> createState() =>
      _ScannedEntriesListState();
}

class _ScannedEntriesListState extends ConsumerState<_ScannedEntriesList> {
  Future<List<ScanResult>>? _resultsFuture;
  String? _lastQuery;
  int? _lastReloadTick;
  int? _lastActiveLen;
  int? _lastSessionLen;

  void _ensureFuture(ScanWorkspaceState ws) {
    final activeLen = ws.activeSessionResults.length;
    final sessionLen = ws.sessions.length;
    if (_resultsFuture == null ||
        _lastQuery != widget.query ||
        _lastReloadTick != widget.reloadTick ||
        _lastActiveLen != activeLen ||
        _lastSessionLen != sessionLen) {
      _lastQuery = widget.query;
      _lastReloadTick = widget.reloadTick;
      _lastActiveLen = activeLen;
      _lastSessionLen = sessionLen;
      final user = ref.read(authProvider).user;
      final storage = ref.read(storageRepositoryProvider);
      _resultsFuture = user != null
          ? storage.searchResultsForOwner(widget.query, ownerId: user.id)
          : storage.searchResults(widget.query);
    }
  }

  Future<bool> _confirmDeleteEntry(
    BuildContext context,
    ScanResult result,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Scanned Entry?'),
        content: Text(
          'Remove "${result.rowKey}" (${result.confirmedValue.isEmpty ? 'empty' : result.confirmedValue}) from scanned history?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    _ensureFuture(ws);

    final sessionTitles = {
      for (final s in ws.sessions) s.id: s.title,
    };

    return FutureBuilder<List<ScanResult>>(
      future: _resultsFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return EmptyStateView(
            icon: Icons.error_outline_rounded,
            title: 'Could Not Load Entries',
            subtitle: '${snapshot.error}',
            action: FilledButton.tonalIcon(
              onPressed: () {
                _lastReloadTick = null;
                widget.onMutated();
              },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rawResults = snapshot.data!;
        final results = applyEntriesFilter(rawResults, widget.filter);

        if (results.isEmpty) {
          return RefreshIndicator(
            onRefresh: () async {
              await ref.read(workspaceProvider.notifier).loadAll();
              widget.onMutated();
            },
            child: ListView(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: EmptyStateView(
                    icon: Icons.manage_search_rounded,
                    title: rawResults.isEmpty
                        ? l10n.t('no_entries_yet')
                        : 'No Entries Match Filters',
                    subtitle: rawResults.isEmpty
                        ? 'Scan any table, bill, form, or text to log verified entries here.'
                        : 'Adjust or clear your active filters from the filter sheet.',
                    action: (widget.filter.activeCount > 0 ||
                            widget.query.isNotEmpty)
                        ? FilledButton.tonalIcon(
                            onPressed: widget.onResetFilters,
                            icon: const Icon(Icons.filter_alt_off_rounded),
                            label: const Text('Clear Filters'),
                          )
                        : FilledButton.tonalIcon(
                            onPressed: () =>
                                ref.read(navIndexProvider.notifier).setIndex(1),
                            icon: const Icon(Icons.document_scanner_outlined),
                            label: Text(l10n.t('nav_scan')),
                          ),
                  ),
                ),
              ],
            ),
          );
        }

        final reviewCount = results
            .where((r) => r.hasLowConfidenceDigits || r.overallConfidence < 0.78)
            .length;

        return RefreshIndicator(
          onRefresh: () async {
            await ref.read(workspaceProvider.notifier).loadAll();
            widget.onMutated();
          },
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s4,
              AppTheme.s16,
              AppTheme.s24,
            ),
            itemCount: results.length + 1,
            separatorBuilder: (_, __) => const SizedBox(height: AppTheme.s8),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            StatusPill(
                              label:
                                  '${results.length} ${results.length == 1 ? 'entry' : 'entries'}',
                              color: scheme.primary,
                              icon: Icons.receipt_long_rounded,
                            ),
                            if (reviewCount > 0)
                              StatusPill(
                                label: '$reviewCount review',
                                color: AppTheme.danger,
                                icon: Icons.warning_amber_rounded,
                              ),
                          ],
                        ),
                      ),
                      if (ws.excelPreview != null)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                          ),
                          onPressed: () => showExcelWorkbookPreviewSheet(
                            context,
                            ws.excelPreview!,
                          ),
                          icon: const Icon(
                            Icons.table_chart_rounded,
                            size: 16,
                          ),
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 130),
                            child: Text(
                              ExcelService.cleanDisplayTitle(
                                ws.excelPreview!.fileName,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              }

              final r = results[index - 1];
              final trimmedVal = r.confirmedValue.trim();
              final isCompactValue = trimmedVal.isNotEmpty &&
                  trimmedVal.length <= 12 &&
                  !trimmedVal.contains('|');
              final formattedLongVal = trimmedVal
                  .split('|')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .join(' • ');
              final valColor =
                  r.hasLowConfidenceDigits ? AppTheme.danger : scheme.primary;
              final sessionTitle = sessionTitles[r.sessionId];

              return Dismissible(
                key: ValueKey(r.id),
                direction: DismissDirection.endToStart,
                confirmDismiss: (_) async {
                  final wsState = ref.read(workspaceProvider);
                  final user = ref.read(authProvider).user;
                  final policy = wsState.activeSheetPolicy;
                  if (policy != null && !policy.canEdit(user)) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: AppTheme.danger,
                          content: Text(policy.editDeniedReason(user)),
                        ),
                      );
                    }
                    return false;
                  }
                  if (!context.mounted) return false;
                  return _confirmDeleteEntry(context, r);
                },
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
                  try {
                    await ref
                        .read(workspaceProvider.notifier)
                        .deleteResultAndUndo(r);
                    widget.onMutated();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Removed ${r.rowKey} entry'),
                        ),
                      );
                    }
                  } catch (e) {
                    widget.onMutated();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: AppTheme.danger,
                          content: Text('Could not remove entry: $e'),
                        ),
                      );
                    }
                  }
                },
                child: SmartCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  onTap: () => _showProofSheet(context, ref, r, sessionTitle),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _ProofThumbnail(path: r.croppedImagePath),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              r.rowLabel.isNotEmpty
                                  ? '${r.rowKey} • ${r.rowLabel}'
                                  : r.rowKey,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (!isCompactValue &&
                                formattedLongVal.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHighest
                                      .withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  formattedLongVal,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onSurface
                                            .withValues(alpha: 0.85),
                                      ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (r.hasLowConfidenceDigits)
                                  StatusPill(
                                    label:
                                        'Check • ${(r.overallConfidence * 100).round()}%',
                                    color: AppTheme.danger,
                                  )
                                else
                                  StatusPill(
                                    label:
                                        '${(r.overallConfidence * 100).round()}%',
                                    color: AppTheme.accent,
                                    icon: Icons.verified_outlined,
                                  ),
                                Text(
                                  [
                                    'Col ${r.targetColumn}',
                                    if (r.excelRowIndex != null)
                                      'R${r.excelRowIndex}',
                                    if (sessionTitle != null &&
                                        sessionTitle.trim().isNotEmpty)
                                      sessionTitle.trim(),
                                  ].join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                if (r.isEncryptedProof)
                                  Icon(
                                    Icons.lock_outline_rounded,
                                    size: 13,
                                    color: scheme.onSurface
                                        .withValues(alpha: 0.55),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (isCompactValue) ...[
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 96),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: valColor.withValues(alpha: 0.11),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              trimmedVal,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: valColor,
                                  ),
                            ),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: scheme.onSurface.withValues(alpha: 0.4),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _showProofSheet(
    BuildContext context,
    WidgetRef ref,
    ScanResult result,
    String? sessionTitle,
  ) {
    showMobileBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final trimmedVal = result.confirmedValue.trim();
        final isShortVal =
            trimmedVal.length <= 14 && !trimmedVal.contains('|');
        final pipeParts = trimmedVal.contains('|')
            ? trimmedVal
                .split('|')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList()
            : const <String>[];
        final valColor =
            result.hasLowConfidenceDigits ? AppTheme.danger : scheme.primary;
        final cachedProof = _ProofImageCache.peek(result.croppedImagePath);

        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.86,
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            result.rowKey,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleLarge,
                          ),
                          if (result.rowLabel.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              result.rowLabel,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                                        color: scheme.onSurface
                                            .withValues(alpha: 0.72),
                                      ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (isShortVal && trimmedVal.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(ctx).width * 0.36,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: valColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            trimmedVal,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: valColor,
                                ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!isShortVal && trimmedVal.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: valColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: valColor.withValues(alpha: 0.22),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trimmedVal,
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: valColor,
                              ),
                        ),
                        if (pipeParts.length > 1) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (var i = 0; i < pipeParts.length; i++)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.surface,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: scheme.outlineVariant,
                                    ),
                                  ),
                                  child: Text(
                                    '${ExcelService.indexToColumnLetter(i)}: ${pipeParts[i]}',
                                    style: Theme.of(ctx).textTheme.labelSmall,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: AppTheme.s16),
                if (result.croppedImagePath.isNotEmpty)
                  FutureBuilder<Uint8List?>(
                    initialData: cachedProof,
                    future: cachedProof != null
                        ? null
                        : _ProofImageCache.load(
                            result.croppedImagePath,
                            (p) => ref
                                .read(imageProcessingServiceProvider)
                                .loadProofImage(p),
                          ),
                    builder: (context, snap) {
                      if (snap.hasData && snap.data != null) {
                        return Container(
                          width: double.infinity,
                          height: 190,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest
                                .withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: scheme.outlineVariant),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(
                              snap.data!,
                              fit: BoxFit.contain,
                            ),
                          ),
                        );
                      }
                      return const SizedBox(
                        height: 90,
                        child: Center(child: Text('Encrypted Proof Ready')),
                      );
                    },
                  )
                else
                  StatusPill(
                    label: sessionTitle != null && sessionTitle.isNotEmpty
                        ? sessionTitle
                        : 'Table Scan Entry',
                    color: scheme.primary,
                    icon: Icons.receipt_long_rounded,
                  ),
                const SizedBox(height: AppTheme.s16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    StatusPill(
                      label:
                          'Row ${result.excelRowIndex ?? '-'} • Col ${result.targetColumn}',
                      color: scheme.primary,
                      icon: Icons.table_rows_outlined,
                    ),
                    StatusPill(
                      label:
                          'Confidence ${(result.overallConfidence * 100).round()}%',
                      color: result.hasLowConfidenceDigits
                          ? AppTheme.danger
                          : AppTheme.accent,
                      icon: Icons.verified_outlined,
                    ),
                    StatusPill(
                      label: result.isEncryptedProof
                          ? 'AES-256 Encrypted'
                          : 'Standard',
                      color: result.isEncryptedProof
                          ? AppTheme.accent
                          : AppTheme.warning,
                      icon: Icons.lock_outline_rounded,
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.s16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await showEditScanEntryDialog(context, ref, result);
                          widget.onMutated();
                        },
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: Text(AppLocalizations.of(context).t('edit')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          final ws = ref.read(workspaceProvider);
                          final targetSession = ws.sessions
                              .cast<ScanSession?>()
                              .firstWhere(
                                (s) => s?.id == result.sessionId,
                                orElse: () => ws.activeSession,
                              );
                          if (targetSession != null) {
                            await ref
                                .read(workspaceProvider.notifier)
                                .selectSession(targetSession);
                          }
                          final loaded = ref.read(workspaceProvider).excelPreview;
                          if (loaded != null && context.mounted) {
                            await showExcelWorkbookPreviewSheet(
                              context,
                              loaded,
                              initialSearchQuery: result.rowKey,
                            );
                          }
                        },
                        icon: const Icon(Icons.table_view_rounded, size: 18),
                        label: Text(AppLocalizations.of(context).t('open_in_sheet')),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.danger,
                        side: BorderSide(
                          color: AppTheme.danger.withValues(alpha: 0.45),
                        ),
                      ),
                      onPressed: () async {
                        final ok = await _confirmDeleteEntry(ctx, result);
                        if (!ok || !ctx.mounted) return;
                        Navigator.pop(ctx);
                        await ref
                            .read(workspaceProvider.notifier)
                            .deleteResultAndUndo(result);
                        widget.onMutated();
                      },
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('Remove'),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(AppLocalizations.of(context).t('close')),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ProofThumbnail extends ConsumerStatefulWidget {
  final String path;

  const _ProofThumbnail({required this.path});

  @override
  ConsumerState<_ProofThumbnail> createState() => _ProofThumbnailState();
}

class _ProofThumbnailState extends ConsumerState<_ProofThumbnail> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _initFuture();
  }

  @override
  void didUpdateWidget(covariant _ProofThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _initFuture();
    }
  }

  void _initFuture() {
    if (widget.path.isEmpty || _ProofImageCache.peek(widget.path) != null) {
      _future = null;
      return;
    }
    _future = _ProofImageCache.load(
      widget.path,
      (p) => ref.read(imageProcessingServiceProvider).loadProofImage(p),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.path.isEmpty) {
      return Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.receipt_long_rounded, color: scheme.primary),
      );
    }

    final cached = _ProofImageCache.peek(widget.path);
    if (cached != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(
          cached,
          width: 50,
          height: 50,
          fit: BoxFit.cover,
        ),
      );
    }

    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasData && snap.data != null) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              snap.data!,
              width: 50,
              height: 50,
              fit: BoxFit.cover,
            ),
          );
        }
        return Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.lock_outline_rounded, size: 20),
        );
      },
    );
  }
}

String _formatRelativeSheetTime(DateTime date) {
  final diff = DateTime.now().difference(date);
  if (diff.inMinutes < 2) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${date.day}/${date.month}';
}

IconData _modeIconForSession(ScanMode mode) {
  switch (mode) {
    case ScanMode.table:
      return Icons.table_chart_rounded;
    case ScanMode.document:
      return Icons.description_outlined;
    case ScanMode.singleValue:
      return Icons.pin_outlined;
  }
}

class _SheetsAndDriveTab extends ConsumerWidget {
  final List<ScanSession> sessions;
  final String query;
  final SessionsFilterState filter;
  final String? selectedCategory;
  final ValueChanged<String?> onCategoryChanged;
  final VoidCallback onResetFilters;

  const _SheetsAndDriveTab({
    required this.sessions,
    required this.query,
    required this.filter,
    required this.selectedCategory,
    required this.onCategoryChanged,
    required this.onResetFilters,
  });

  Future<void> _showActiveWorkbookMenu(
    BuildContext context,
    WidgetRef ref,
    ExcelWorkbookPreview preview,
    ScanWorkspaceState ws,
    dynamic policy,
  ) async {
    final displayTitle = ExcelService.cleanDisplayTitle(preview.fileName);
    final action = await showMobileBottomSheet<String>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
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
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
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
                            displayTitle.isEmpty ? preview.fileName : displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                          Text(
                            '${preview.activeSheet} • ${preview.totalDataRows} rows • ${preview.headers.length} cols',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                Text(
                  'Edit & Sheet Actions',
                  style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 4),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.drive_file_rename_outline,
                    color: scheme.primary,
                  ),
                  title: const Text('Edit Excel Title (Rename)'),
                  subtitle: Text(
                    preview.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(ctx, 'rename'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.edit_note_rounded,
                    color: AppTheme.accent,
                  ),
                  title: const Text('Open Full Sheet Editor'),
                  subtitle: const Text('Edit cells, formulas, tabs & totals'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(ctx, 'open'),
                ),
                if (ws.activeSession != null) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.document_scanner_outlined),
                    title: const Text('Scan into This Sheet'),
                    onTap: () => Navigator.pop(ctx, 'scan'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.copy_all_outlined),
                    title: const Text('Duplicate Workbook'),
                    onTap: () => Navigator.pop(ctx, 'duplicate'),
                  ),
                ],
                const Divider(height: 18),
                Text(
                  'Share & Export',
                  style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 4),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.ios_share_rounded),
                  title: const Text('Share .xlsx & Create New Link'),
                  subtitle: const Text(
                    'Send file or new link (Edit / View Only / Restricted)',
                  ),
                  onTap: () => Navigator.pop(ctx, 'share'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.link_rounded),
                  title: const Text('Open Shared Link'),
                  subtitle: const Text('Paste Smart Excel or Google Sheet URL'),
                  onTap: () => Navigator.pop(ctx, 'open_link'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.cloud_upload_outlined,
                    color: AppTheme.accent,
                  ),
                  title: const Text('Convert to Google Sheet (Drive)'),
                  onTap: () => Navigator.pop(ctx, 'gsheet'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.picture_as_pdf_outlined),
                  title: const Text('Export A4 PDF'),
                  onTap: () => Navigator.pop(ctx, 'pdf'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.table_rows_outlined),
                  title: const Text('Export & Share CSV'),
                  onTap: () => Navigator.pop(ctx, 'csv'),
                ),
                if (policy != null) ...[
                  const Divider(height: 18),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.admin_panel_settings_outlined),
                    title: const Text('Sheet Access & Ownership'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(ctx, 'access'),
                  ),
                ],
                if (ws.activeSession != null) ...[
                  const Divider(height: 18),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppTheme.danger,
                    ),
                    title: const Text(
                      'Move to Trash',
                      style: TextStyle(color: AppTheme.danger),
                    ),
                    onTap: () => Navigator.pop(ctx, 'delete'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (action == null || !context.mounted) return;
    if (action == 'open') {
      await showExcelWorkbookPreviewSheet(context, preview);
      return;
    } else if (action == 'rename') {
      if (ws.activeSession != null) {
        await showRenameSessionDialog(context, ref, ws.activeSession!);
      } else {
        final nextTitle = await showEditTitleDialog(
          context,
          dialogTitle: 'Edit Excel Title',
          fieldLabel: 'Sheet Name',
          initialText: displayTitle,
        );
        if (nextTitle != null && nextTitle.isNotEmpty) {
          await ref
              .read(workspaceProvider.notifier)
              .renameActiveWorkbookTitle(nextTitle);
        }
      }
      return;
    } else if (action == 'scan' && ws.activeSession != null) {
      ref.read(navIndexProvider.notifier).setIndex(1);
      return;
    } else if (action == 'duplicate' && ws.activeSession != null) {
      await _handleSessionAction(context, ref, ws.activeSession!, 'duplicate');
      return;
    } else if (action == 'delete' && ws.activeSession != null) {
      await _handleSessionAction(context, ref, ws.activeSession!, 'delete');
      return;
    }
    if (action == 'pdf') {
      try {
        final pdfSvc = ref.read(pdfReportServiceProvider);
        final brand = ref.read(brandReportConfigProvider);
        final bytes = await pdfSvc.buildSheetPdf(
          title: preview.fileName,
          sheetName: preview.activeSheet,
          headers: preview.headers,
          rows: preview.sampleRows,
          accountEmail: ws.googleAccount?.email,
          brand: brand,
        );
        await pdfSvc.shareOrPrintPdf(
          bytes: bytes,
          fileName: '${preview.fileName}.pdf',
        );
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.danger,
              content: Text('PDF export failed: $e'),
            ),
          );
        }
      }
    } else if (action == 'csv') {
      try {
        final excelSvc = ref.read(excelServiceProvider);
        final path = (preview.headers.isNotEmpty || preview.sampleRows.isNotEmpty)
            ? await excelSvc.exportWorkbookPreviewToCsv(preview)
            : await excelSvc.exportResultsToCsv(
                sessionTitle: ws.activeSession?.title ?? displayTitle,
                results: ws.activeSessionResults,
              );
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(path, mimeType: 'text/csv')],
            subject: '$displayTitle.csv',
            text: '$displayTitle (${preview.activeSheet})',
          ),
        );
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.danger,
              content: Text('CSV export failed: $e'),
            ),
          );
        }
      }
    } else if (action == 'share') {
      await shareExcelWorkbookSheet(context, ref, preview: preview);
    } else if (action == 'open_link') {
      final linkCtrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (dCtx) => AlertDialog(
          title: const Text('Open Shared Sheet Link'),
          content: TextField(
            controller: linkCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Paste smartexcel://sheet?... or Google Sheet link',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dCtx, true),
              child: const Text('Open'),
            ),
          ],
        ),
      );
      final rawUrl = linkCtrl.text.trim();
      linkCtrl.dispose();
      if (ok == true && rawUrl.isNotEmpty && context.mounted) {
        try {
          final opened =
              await ref.read(workspaceProvider.notifier).openSharedLink(rawUrl);
          if (context.mounted) {
            await showExcelWorkbookPreviewSheet(context, opened);
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
            );
          }
        }
      }
    } else if (action == 'gsheet') {
      try {
        await ref
            .read(workspaceProvider.notifier)
            .syncActiveWorkbookToGoogleDrive(convertToGoogleSheet: true);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text('Converted Excel to Google Sheet in Drive!'),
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
    } else if (action == 'access') {
      await showSheetAccessDialog(context, ref);
    }
  }

  Future<void> _handleSessionAction(
    BuildContext context,
    WidgetRef ref,
    ScanSession session,
    String action,
  ) async {
    if (action == 'open') {
      await ref.read(workspaceProvider.notifier).selectSession(session);
      final loaded = ref.read(workspaceProvider).excelPreview;
      if (loaded != null && context.mounted) {
        await showExcelWorkbookPreviewSheet(context, loaded);
      }
      return;
    }

    if (action == 'scan') {
      await ref.read(workspaceProvider.notifier).selectSession(session);
      ref.read(navIndexProvider.notifier).setIndex(1);
      return;
    }

    if (action == 'share') {
      await ref.read(workspaceProvider.notifier).selectSession(session);
      final loaded = ref.read(workspaceProvider).excelPreview;
      if (loaded != null && context.mounted) {
        await shareExcelWorkbookSheet(context, ref, preview: loaded);
      } else if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.danger,
            content: Text('Workbook file not ready to share yet.'),
          ),
        );
      }
      return;
    }

    if (action == 'pin') {
      await ref.read(workspaceProvider.notifier).togglePinSession(session);
      return;
    }

    if (action == 'rename') {
      await showRenameSessionDialog(context, ref, session);
      return;
    }

    if (action == 'duplicate') {
      final copy =
          await ref.read(workspaceProvider.notifier).duplicateSession(session);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text('Created "${copy.title}"'),
          ),
        );
      }
      return;
    }

    if (action == 'category') {
      await showCategoryPickerSheet(context, ref, session);
      return;
    }

    if (action == 'delete') {
      final l10n = AppLocalizations.of(context);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.t('move_to_trash_title')),
          content: Text(
            'Move "${session.title}" to Trash? You can restore it within 7 days.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.t('move_to_trash')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await ref.read(workspaceProvider.notifier).moveSessionToTrash(session.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Moved "${session.title}" to Trash'),
            action: SnackBarAction(
              label: l10n.t('undo'),
              onPressed: () => ref
                  .read(workspaceProvider.notifier)
                  .restoreSessionFromTrash(session.id),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider);
    final preview = ws.excelPreview;
    final googleCfg = ws.googleExcelConfig;
    final policy = ws.activeSheetPolicy;
    final baseFiltered = applySessionsFilter(sessions, filter, query);
    final filteredSessions = selectedCategory == null
        ? baseFiltered
        : selectedCategory == '__pinned__'
            ? baseFiltered.where((s) => s.isPinned).toList()
            : baseFiltered
                .where((s) => s.category == selectedCategory)
                .toList();
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return RefreshIndicator(
      onRefresh: () => ref.read(workspaceProvider.notifier).loadAll(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s4,
          AppTheme.s16,
          AppTheme.s24,
        ),
        children: [
          // 1. Clean Top Workbook Actions Bar (Upload highlighted + New + Google)
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 11,
                    ),
                  ),
                  onPressed: () => pickAndUploadExcelWorkbook(
                    context,
                    ref,
                    activateOnCurrentSession: true,
                    openEditorOnSuccess: true,
                  ),
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Upload', maxLines: 1),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 11,
                    ),
                  ),
                  onPressed: () async {
                    final created = await showCreateNewSheetBottomSheet(context, ref);
                    if (created != null && context.mounted) {
                      await showExcelWorkbookPreviewSheet(context, created);
                    }
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('New', maxLines: 1),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 11,
                    ),
                  ),
                  onPressed: () async {
                    final outcome =
                        await showGoogleDrivePickerSheet(context, ref);
                    if (outcome != null && context.mounted) {
                      await showExcelWorkbookPreviewSheet(
                        context,
                        outcome.preview,
                      );
                    }
                  },
                  icon: const Icon(Icons.add_to_drive_rounded, size: 18),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      ws.googleAccount != null ? 'Drive' : 'Google',
                      maxLines: 1,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s12),

          // 2. Active Workbook Hero Card
          SmartCard(
            borderColor: preview != null
                ? AppTheme.accent.withValues(alpha: 0.45)
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (preview != null) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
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
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    ExcelService.cleanDisplayTitle(
                                      preview.fileName,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        AppTheme.accent.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'Active',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${preview.activeSheet} • ${preview.totalDataRows} rows • ${preview.headers.length} cols'
                              '${googleCfg != null ? ' • Synced' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'More Options',
                        icon: const Icon(Icons.more_horiz_rounded),
                        onPressed: () => _showActiveWorkbookMenu(
                          context,
                          ref,
                          preview,
                          ws,
                          policy,
                        ),
                      ),
                    ],
                  ),
                  if (preview.headers.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _InlineSheetMiniPreview(
                      preview: preview,
                      onOpenFullEditor: () =>
                          showExcelWorkbookPreviewSheet(context, preview),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.accent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () =>
                              showExcelWorkbookPreviewSheet(context, preview),
                          icon: const Icon(Icons.edit_note_rounded, size: 19),
                          label: const Text(
                            'Open Sheet Editor',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: 'Share .xlsx',
                        onPressed: () => shareExcelWorkbookSheet(
                          context,
                          ref,
                          preview: preview,
                        ),
                        icon: const Icon(Icons.share_outlined, size: 20),
                      ),
                    ],
                  ),
                ] else ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => pickAndUploadExcelWorkbook(
                      context,
                      ref,
                      activateOnCurrentSession: true,
                      openEditorOnSuccess: true,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.upload_file_rounded,
                            color: scheme.primary,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'No Active Sheet',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Tap to upload Excel, PDF, PPT, TXT, or Image — or pick a saved sheet below.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: scheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: AppTheme.s20),
          SectionHeader(
            title: '${l10n.t('saved_sheets')} (${filteredSessions.length})',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ws.trashedSessions.isNotEmpty)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => showTrashedSheetsModal(context, ref),
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: Text('${l10n.t('trash_short')} (${ws.trashedSessions.length})'),
                  )
                else
                  IconButton(
                    tooltip: l10n.t('trash_title'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => showTrashedSheetsModal(context, ref),
                    icon: const Icon(Icons.delete_sweep_outlined, size: 19),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s4),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text(l10n.t('all')),
                    selected: selectedCategory == null,
                    onSelected: (_) => onCategoryChanged(null),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    avatar: const Icon(Icons.push_pin_outlined, size: 15),
                    label: Text(l10n.t('pinned_filter')),
                    selected: selectedCategory == '__pinned__',
                    onSelected: (_) => onCategoryChanged(
                      selectedCategory == '__pinned__' ? null : '__pinned__',
                    ),
                  ),
                ),
                for (final cat in kSheetCategories)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: Text(cat),
                      selected: selectedCategory == cat,
                      onSelected: (_) => onCategoryChanged(
                        selectedCategory == cat ? null : cat,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s8),
          if (filteredSessions.isEmpty)
            EmptyStateView(
              icon: Icons.folder_off_outlined,
              title: sessions.isEmpty ? 'No Saved Sheets Yet' : 'No Matching Sheets',
              subtitle: sessions.isEmpty
                  ? 'Create a new workbook or scan a table to save your first sheet.'
                  : 'Clear your search or filter options.',
              action: (filter.activeCount > 0 || query.isNotEmpty)
                  ? FilledButton.tonalIcon(
                      onPressed: onResetFilters,
                      icon: const Icon(Icons.filter_alt_off_rounded),
                      label: const Text('Clear Filters'),
                    )
                  : null,
            )
          else
            ...filteredSessions.map(
              (s) {
                final isActive = ws.activeSession?.id == s.id;
                final accentColor = isActive ? AppTheme.accent : scheme.primary;

                return Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s8),
                  child: SmartCard(
                    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                    borderColor:
                        isActive ? AppTheme.accent.withValues(alpha: 0.65) : null,
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      await _handleSessionAction(context, ref, s, 'open');
                    },
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: accentColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            _modeIconForSession(s.mode),
                            color: accentColor,
                            size: 21,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      s.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                  if (s.isPinned) ...[
                                    const SizedBox(width: 5),
                                    Icon(
                                      Icons.push_pin_rounded,
                                      size: 14,
                                      color: scheme.primary,
                                    ),
                                  ],
                                  if (s.category.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: scheme.primary
                                            .withValues(alpha: 0.10),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        s.category,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: scheme.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (isActive) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.accent
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Text(
                                        'Active',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${s.sheetName} • ${s.scannedCount == 0 ? 'Ready' : '${s.scannedCount} entries'} • ${_formatRelativeSheetTime(s.updatedAt)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    s.isSynced
                                        ? Icons.cloud_done_outlined
                                        : Icons.offline_pin_outlined,
                                    size: 14,
                                    color: s.isSynced
                                        ? AppTheme.accent
                                        : scheme.onSurface
                                            .withValues(alpha: 0.45),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Sheet Actions',
                          icon: Icon(
                            Icons.more_vert_rounded,
                            color: scheme.onSurface.withValues(alpha: 0.65),
                          ),
                          onSelected: (action) =>
                              _handleSessionAction(context, ref, s, action),
                          itemBuilder: (ctx) => [
                            PopupMenuItem(
                              value: 'open',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.edit_note_rounded),
                                title: Text(l10n.t('open_sheet_editor')),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'scan',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(
                                  Icons.document_scanner_outlined,
                                ),
                                title: Text(l10n.t('scan_into_sheet')),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'pin',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  s.isPinned
                                      ? Icons.push_pin_outlined
                                      : Icons.push_pin_rounded,
                                ),
                                title: Text(
                                  s.isPinned
                                      ? l10n.t('unpin_sheet')
                                      : l10n.t('pin_sheet'),
                                ),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'rename',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading:
                                    const Icon(Icons.drive_file_rename_outline),
                                title: Text(l10n.t('rename_sheet')),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'duplicate',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.copy_all_outlined),
                                title: Text(l10n.t('duplicate_sheet')),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'category',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.label_outline_rounded),
                                title: Text(l10n.t('set_category')),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'share',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.ios_share_rounded),
                                title: Text(l10n.t('share_xlsx')),
                              ),
                            ),
                            const PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'delete',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: AppTheme.danger,
                                ),
                                title: Text(
                                  l10n.t('move_to_trash'),
                                  style:
                                      const TextStyle(color: AppTheme.danger),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _InlineSheetMiniPreview extends StatelessWidget {
  final ExcelWorkbookPreview preview;
  final VoidCallback onOpenFullEditor;

  const _InlineSheetMiniPreview({
    required this.preview,
    required this.onOpenFullEditor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visibleHeaders = preview.headers.take(5).toList();
    final visibleRows = preview.sampleRows.take(4).toList();
    final colCount = visibleHeaders.length;
    final extraCols = preview.headers.length - colCount;
    if (colCount == 0) return const SizedBox.shrink();

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onOpenFullEditor,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.8),
          ),
          borderRadius: BorderRadius.circular(12),
          color: scheme.surface,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: constraints.maxWidth,
                    ),
                    child: Table(
                      defaultColumnWidth: const IntrinsicColumnWidth(),
                      columnWidths: const {
                        0: FixedColumnWidth(32),
                      },
                      border: TableBorder.symmetric(
                        inside: BorderSide(
                          color: scheme.outlineVariant.withValues(alpha: 0.55),
                          width: 0.7,
                        ),
                      ),
                      children: [
                        TableRow(
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.08),
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 7,
                              ),
                              child: Text(
                                '#',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSurface
                                      .withValues(alpha: 0.55),
                                ),
                              ),
                            ),
                            for (var i = 0; i < colCount; i++)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                child: Text(
                                  visibleHeaders[i].trim().isEmpty
                                      ? ExcelService.indexToColumnLetter(i)
                                      : visibleHeaders[i].trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        if (visibleRows.isEmpty)
                          TableRow(
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 8,
                                ),
                                child: Text(
                                  '1',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ),
                              for (var i = 0; i < colCount; i++)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    i == 0 ? 'No rows yet' : '',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ),
                            ],
                          )
                        else
                          for (var r = 0; r < visibleRows.length; r++)
                            TableRow(
                              decoration: BoxDecoration(
                                color: r.isOdd
                                    ? scheme.surfaceContainerHighest
                                        .withValues(alpha: 0.22)
                                    : scheme.surface,
                              ),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 7,
                                  ),
                                  child: Text(
                                    '${r + 1}',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: scheme.onSurface
                                              .withValues(alpha: 0.5),
                                        ),
                                  ),
                                ),
                                for (var c = 0; c < colCount; c++)
                                  Builder(
                                    builder: (context) {
                                      final cellVal = c < visibleRows[r].length
                                          ? visibleRows[r][c]
                                          : '';
                                      final isNumeric = double.tryParse(
                                            cellVal.replaceAll(',', '').trim(),
                                          ) !=
                                          null;
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 7,
                                        ),
                                        child: Text(
                                          cellVal,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: isNumeric
                                              ? TextAlign.end
                                              : TextAlign.start,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                      ],
                    ),
                  ),
                );
              },
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.30),
                border: Border(
                  top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.55),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        preview.totalDataRows > visibleRows.length
                            ? 'Showing ${visibleRows.length} of ${preview.totalDataRows} rows'
                            : 'Tap preview to edit cells',
                        if (extraCols > 0) '+$extraCols cols',
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Edit Grid →',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
