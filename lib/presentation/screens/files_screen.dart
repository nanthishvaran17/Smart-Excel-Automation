import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  const FilesScreen({super.key});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  int _tabIndex = 0; // 0 = Scanned Entries, 1 = Sheets & Drive
  EntriesFilterState _entriesFilter = EntriesFilterState.empty;
  SessionsFilterState _sessionsFilter = SessionsFilterState.empty;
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
                        value: 0,
                        label: Text(
                          l10n.t('entries_tab'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: const Icon(Icons.image_search_rounded),
                      ),
                      ButtonSegment(
                        value: 1,
                        label: Text(
                          l10n.t('workbooks_tab'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: const Icon(Icons.table_chart_outlined),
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
                    onResetFilters: () => setState(() {
                      _query = '';
                      _searchCtrl.clear();
                      _sessionsFilter = SessionsFilterState.empty;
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

class _ScannedEntriesList extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final storage = ref.watch(storageRepositoryProvider);
    final ws = ref.watch(workspaceProvider);

    return FutureBuilder<List<ScanResult>>(
      key: ValueKey('results_${query}_${ws.activeSessionResults.length}_$reloadTick'),
      future: storage.searchResults(query),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return EmptyStateView(
            icon: Icons.error_outline_rounded,
            title: 'Could Not Load Entries',
            subtitle: '${snapshot.error}',
            action: FilledButton.tonalIcon(
              onPressed: onMutated,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rawResults = snapshot.data!;
        final results = applyEntriesFilter(rawResults, filter);

        if (results.isEmpty) {
          return RefreshIndicator(
            onRefresh: () async {
              await ref.read(workspaceProvider.notifier).loadAll();
              onMutated();
            },
            child: ListView(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: EmptyStateView(
                    icon: Icons.manage_search_rounded,
                    title: rawResults.isEmpty
                        ? 'No Scanned Entries Yet'
                        : 'No Entries Match Filters',
                    subtitle: rawResults.isEmpty
                        ? 'Scan any table, bill, form, or text to convert it into your sheet.'
                        : 'Adjust or clear your active filters from the filter sheet.',
                    action: (filter.activeCount > 0 || query.isNotEmpty)
                        ? FilledButton.tonalIcon(
                            onPressed: onResetFilters,
                            icon: const Icon(Icons.filter_alt_off_rounded),
                            label: const Text('Clear Filters'),
                          )
                        : null,
                  ),
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: () async {
            await ref.read(workspaceProvider.notifier).loadAll();
            onMutated();
          },
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s8,
              AppTheme.s16,
              AppTheme.s24,
            ),
            itemCount: results.length,
            separatorBuilder: (_, __) => const SizedBox(height: AppTheme.s8),
            itemBuilder: (context, index) {
              final r = results[index];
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
                  return true;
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
                    onMutated();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Removed ${r.rowKey} entry'),
                        ),
                      );
                    }
                  } catch (e) {
                    onMutated();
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
                    horizontal: 14,
                    vertical: 12,
                  ),
                  onTap: () => _showProofSheet(context, ref, r),
                  child: Row(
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
                            const SizedBox(height: 5),
                            StatusPill(
                              label:
                                  'Col ${r.targetColumn} • ${(r.overallConfidence * 100).round()}%',
                              color: r.hasLowConfidenceDigits
                                  ? AppTheme.danger
                                  : AppTheme.accent,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppTheme.s8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 108),
                        child: Text(
                          r.confirmedValue,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: r.hasLowConfidenceDigits
                                    ? AppTheme.danger
                                    : AppTheme.primary,
                              ),
                        ),
                      ),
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
  ) {
    showMobileBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final trimmedVal = result.confirmedValue.trim();
        final isShortVal = trimmedVal.length <= 14;
        final valColor =
            result.hasLowConfidenceDigits ? AppTheme.danger : AppTheme.primary;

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
                      color: valColor.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: valColor.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      trimmedVal,
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: valColor,
                          ),
                    ),
                  ),
                ],
                const SizedBox(height: AppTheme.s16),
                if (result.croppedImagePath.isNotEmpty)
                  FutureBuilder<Uint8List?>(
                    future: ref
                        .read(imageProcessingServiceProvider)
                        .loadProofImage(result.croppedImagePath),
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
                  const StatusPill(
                    label: 'Table Scan Entry',
                    color: AppTheme.primary,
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
                      color: AppTheme.primary,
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
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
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

class _SheetsAndDriveTab extends ConsumerWidget {
  final List<ScanSession> sessions;
  final String query;
  final SessionsFilterState filter;
  final VoidCallback onResetFilters;

  const _SheetsAndDriveTab({
    required this.sessions,
    required this.query,
    required this.filter,
    required this.onResetFilters,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ws = ref.watch(workspaceProvider);
    final preview = ws.excelPreview;
    final googleCfg = ws.googleExcelConfig;
    final policy = ws.activeSheetPolicy;
    final scheme = Theme.of(context).colorScheme;
    final filteredSessions = applySessionsFilter(sessions, filter, query);

    return RefreshIndicator(
      onRefresh: () => ref.read(workspaceProvider.notifier).loadAll(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        children: [
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (preview != null) ...[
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
                              ExcelService.cleanDisplayTitle(preview.fileName),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              '${preview.activeSheet} • ${preview.totalDataRows} rows • ${preview.headers.length} cols'
                              '${googleCfg != null ? ' • Google Synced' : ''}',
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
                        onPressed: () async {
                          final action = await showMobileBottomSheet<String>(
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
                                    preview.fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(ctx).textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: AppTheme.s8),
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(Icons.ios_share_rounded),
                                    title: const Text('Share .xlsx Workbook'),
                                    onTap: () => Navigator.pop(ctx, 'share'),
                                  ),
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(
                                      Icons.cloud_upload_outlined,
                                      color: AppTheme.accent,
                                    ),
                                    title: const Text(
                                      'Convert to Google Sheet (Drive)',
                                    ),
                                    onTap: () => Navigator.pop(ctx, 'gsheet'),
                                  ),
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(
                                      Icons.picture_as_pdf_outlined,
                                    ),
                                    title: const Text('Export A4 PDF'),
                                    onTap: () => Navigator.pop(ctx, 'pdf'),
                                  ),
                                  if (ws.activeSession != null)
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(Icons.table_rows_outlined),
                                      title: const Text('Export CSV'),
                                      onTap: () => Navigator.pop(ctx, 'csv'),
                                    ),
                                  if (policy != null)
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(
                                        Icons.admin_panel_settings_outlined,
                                      ),
                                      title: const Text('Sheet Access & Ownership'),
                                      onTap: () => Navigator.pop(ctx, 'access'),
                                    ),
                                  const Divider(height: 12),
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(
                                      Icons.content_paste_go_rounded,
                                    ),
                                    title: const Text('Paste Text → Excel'),
                                    onTap: () => Navigator.pop(ctx, 'paste'),
                                  ),
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(
                                      Icons.compare_arrows_rounded,
                                    ),
                                    title: const Text('Compare Two Sheets'),
                                    onTap: () => Navigator.pop(ctx, 'compare'),
                                  ),
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(Icons.call_merge_rounded),
                                    title: const Text('Merge / Split Workbooks'),
                                    onTap: () => Navigator.pop(ctx, 'merge'),
                                  ),
                                ],
                              ),
                            ),
                          );
                          if (action == null || !context.mounted) return;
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
                          } else if (action == 'csv' &&
                              ws.activeSession != null) {
                            try {
                              final path = await ref
                                  .read(excelServiceProvider)
                                  .exportResultsToCsv(
                                    sessionTitle: ws.activeSession!.title,
                                    results: ws.activeSessionResults,
                                  );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.accent,
                                    content: Text('CSV exported to $path'),
                                  ),
                                );
                              }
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
                            await shareExcelWorkbookSheet(
                              context,
                              ref,
                              preview: preview,
                            );
                          } else if (action == 'gsheet') {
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
                          } else if (action == 'access') {
                            await showSheetAccessDialog(context, ref);
                          } else if (action == 'paste') {
                            final updated = await showPasteTextToExcelSheet(
                              context,
                              ref,
                              preview,
                            );
                            if (updated != null && context.mounted) {
                              await showExcelWorkbookPreviewSheet(
                                context,
                                updated,
                              );
                            }
                          } else if (action == 'compare') {
                            final updated = await showCompareTwoSheetsSheet(
                              context,
                              ref,
                              preview,
                            );
                            if (updated != null && context.mounted) {
                              await showExcelWorkbookPreviewSheet(
                                context,
                                updated,
                              );
                            }
                          } else if (action == 'merge') {
                            final updated =
                                await showMergeOrSplitWorkbooksSheet(
                              context,
                              ref,
                              preview,
                            );
                            if (updated != null && context.mounted) {
                              await showExcelWorkbookPreviewSheet(
                                context,
                                updated,
                              );
                            }
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (preview.headers.isNotEmpty) ...[
                    _InlineSheetMiniPreview(
                      preview: preview,
                      onOpenFullEditor: () =>
                          showExcelWorkbookPreviewSheet(context, preview),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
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
                  const SizedBox(height: 8),
                ] else ...[
                  Text(
                    'No Sheet Loaded',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Create a new sheet, upload an Excel file, or connect Google Drive.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                        ),
                        onPressed: () =>
                            showCreateNewSheetBottomSheet(context, ref),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('New', maxLines: 1),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                        ),
                        onPressed: () => pickAndUploadExcelWorkbook(
                          context,
                          ref,
                          activateOnCurrentSession: true,
                        ),
                        icon: const Icon(Icons.upload_file_rounded, size: 17),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Upload', maxLines: 1),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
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
                        icon: const Icon(Icons.add_to_drive_rounded, size: 17),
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
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s20),
          SectionHeader(
            title: 'Saved Sheets (${filteredSessions.length})',
            trailing: Text(
              'Tap any sheet to open',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: AppTheme.s8),
          if (filteredSessions.isEmpty)
            EmptyStateView(
              icon: Icons.folder_off_outlined,
              title: 'No Matching Sheets',
              subtitle: 'Clear your search or filter options.',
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
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s8),
                  child: SmartCard(
                    borderColor:
                        isActive ? AppTheme.accent.withValues(alpha: 0.65) : null,
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      await ref.read(workspaceProvider.notifier).selectSession(s);
                      final loadedPreview =
                          ref.read(workspaceProvider).excelPreview;
                      if (loadedPreview != null && context.mounted) {
                        await showExcelWorkbookPreviewSheet(
                          context,
                          loadedPreview,
                        );
                      }
                    },
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: (isActive
                                  ? AppTheme.accent
                                  : AppTheme.primary)
                              .withValues(alpha: 0.14),
                          child: Text(
                            '${s.scannedCount}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color:
                                  isActive ? AppTheme.accent : AppTheme.primary,
                            ),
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
                              const SizedBox(height: 2),
                              Text(
                                '${s.sheetName} • Col ${s.targetColumn} • ${s.scannedCount} scanned',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Scan Into Sheet',
                          onPressed: () async {
                            HapticFeedback.selectionClick();
                            await ref
                                .read(workspaceProvider.notifier)
                                .selectSession(s);
                            ref.read(navIndexProvider.notifier).setIndex(1);
                          },
                          icon: Icon(
                            Icons.document_scanner_outlined,
                            color: scheme.primary,
                            size: 20,
                          ),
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
    final visibleHeaders = preview.headers.take(6).toList();
    final visibleRows = preview.sampleRows.take(4).toList();
    final colCount = visibleHeaders.length;
    if (colCount == 0) return const SizedBox.shrink();

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onOpenFullEditor,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border.all(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
          color: scheme.surface,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: MediaQuery.sizeOf(context).width - 64,
                ),
                child: Table(
                  defaultColumnWidth: const IntrinsicColumnWidth(),
                  border: TableBorder.symmetric(
                    inside: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.6),
                      width: 0.7,
                    ),
                  ),
                  children: [
                    TableRow(
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.10),
                      ),
                      children: [
                        for (var i = 0; i < colCount; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            child: Text(
                              visibleHeaders[i].trim().isEmpty
                                  ? 'Col ${ExcelService.indexToColumnLetter(i)}'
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
                          for (var i = 0; i < colCount; i++)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Text(
                                i == 0 ? 'No rows yet' : '',
                                style: Theme.of(context).textTheme.bodySmall,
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
                                    .withValues(alpha: 0.25)
                                : scheme.surface,
                          ),
                          children: [
                            for (var c = 0; c < colCount; c++)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                child: Text(
                                  c < visibleRows[r].length
                                      ? visibleRows[r][c]
                                      : '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                border: Border(
                  top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      preview.sampleRows.length > 4
                          ? '+ ${preview.sampleRows.length - 4} more rows'
                          : 'Tap preview to edit cells',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Full View →',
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
