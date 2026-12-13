import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/google_drive_picker_sheet.dart';
import '../widgets/sheet_access_dialog.dart';

enum MarkReviewFilter {
  all('All'),
  needsReview('Needs Review'),
  lowConfidence('Low Confidence'),
  mismatches('Mismatches'),
  verified('Verified');

  final String label;
  const MarkReviewFilter(this.label);
}

enum MarkResultFilter {
  all('All'),
  pass('Pass (≥40)'),
  fail('Fail (<40)'),
  absent('Absent (AB)'),
  specialHold('MP / WH');

  final String label;
  const MarkResultFilter(this.label);
}

enum MarkSortOption {
  latest('Latest Scanned'),
  regAsc('Register No (A–Z)'),
  highestMark('Highest Mark'),
  lowestMark('Lowest Mark'),
  lowestConfidence('Lowest Confidence');

  final String label;
  const MarkSortOption(this.label);
}

class MarksFilterState {
  final MarkReviewFilter reviewFilter;
  final MarkResultFilter resultFilter;
  final String? columnFilter;
  final bool withProofOnly;
  final bool encryptedOnly;
  final MarkSortOption sortOption;

  const MarksFilterState({
    this.reviewFilter = MarkReviewFilter.all,
    this.resultFilter = MarkResultFilter.all,
    this.columnFilter,
    this.withProofOnly = false,
    this.encryptedOnly = false,
    this.sortOption = MarkSortOption.latest,
  });

  static const empty = MarksFilterState();

  int get activeCount {
    var count = 0;
    if (reviewFilter != MarkReviewFilter.all) count++;
    if (resultFilter != MarkResultFilter.all) count++;
    if (columnFilter != null) count++;
    if (withProofOnly) count++;
    if (encryptedOnly) count++;
    if (sortOption != MarkSortOption.latest) count++;
    return count;
  }

  MarksFilterState copyWith({
    MarkReviewFilter? reviewFilter,
    MarkResultFilter? resultFilter,
    String? columnFilter,
    bool clearColumnFilter = false,
    bool? withProofOnly,
    bool? encryptedOnly,
    MarkSortOption? sortOption,
  }) {
    return MarksFilterState(
      reviewFilter: reviewFilter ?? this.reviewFilter,
      resultFilter: resultFilter ?? this.resultFilter,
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
  booklet('Booklet'),
  table('Table'),
  singleValue('Single');

  final String label;
  const SessionModeFilter(this.label);
}

enum SessionSyncFilter {
  all('All'),
  synced('Synced'),
  offlineSaved('Offline Saved');

  final String label;
  const SessionSyncFilter(this.label);
}

enum SessionSortOption {
  latestUpdated('Latest Updated'),
  highestProgress('Most Progress'),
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

List<ScanResult> applyMarksFilter(
  List<ScanResult> input,
  MarksFilterState filter, {
  double passMarks = 40,
}) {
  final filtered = input.where((r) {
    switch (filter.reviewFilter) {
      case MarkReviewFilter.all:
        break;
      case MarkReviewFilter.needsReview:
        if (!r.hasLowConfidenceDigits &&
            !r.hasDualEntryMismatch &&
            !r.hasTotalMismatch) {
          return false;
        }
      case MarkReviewFilter.lowConfidence:
        if (!r.hasLowConfidenceDigits && r.overallConfidence >= 0.78) {
          return false;
        }
      case MarkReviewFilter.mismatches:
        if (!r.hasDualEntryMismatch && !r.hasTotalMismatch) {
          return false;
        }
      case MarkReviewFilter.verified:
        if (r.hasLowConfidenceDigits ||
            r.hasDualEntryMismatch ||
            r.hasTotalMismatch ||
            r.overallConfidence < 0.78) {
          return false;
        }
    }

    final valUpper = r.confirmedValue.trim().toUpperCase();
    final mark = r.numericMark;
    switch (filter.resultFilter) {
      case MarkResultFilter.all:
        break;
      case MarkResultFilter.pass:
        if (mark == null || mark < passMarks) return false;
      case MarkResultFilter.fail:
        if (mark == null || mark >= passMarks) return false;
      case MarkResultFilter.absent:
        if (r.specialStatus != MarkSpecialStatus.absent && valUpper != 'AB') {
          return false;
        }
      case MarkResultFilter.specialHold:
        if (r.specialStatus != MarkSpecialStatus.malpractice &&
            r.specialStatus != MarkSpecialStatus.withheld &&
            valUpper != 'MP' &&
            valUpper != 'WH') {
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
      case MarkSortOption.latest:
        return b.scannedAt.compareTo(a.scannedAt);
      case MarkSortOption.regAsc:
        return a.registerNumber.compareTo(b.registerNumber);
      case MarkSortOption.highestMark:
        final am = a.numericMark ?? -1;
        final bm = b.numericMark ?? -1;
        return bm.compareTo(am);
      case MarkSortOption.lowestMark:
        final am = a.numericMark ?? double.infinity;
        final bm = b.numericMark ?? double.infinity;
        return am.compareTo(bm);
      case MarkSortOption.lowestConfidence:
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
          s.subjectName.toLowerCase().contains(q) ||
          s.staffName.toLowerCase().contains(q) ||
          s.excelFilePath.toLowerCase().contains(q) ||
          s.sheetName.toLowerCase().contains(q);
      if (!matches) return false;
    }

    switch (filter.modeFilter) {
      case SessionModeFilter.all:
        break;
      case SessionModeFilter.booklet:
        if (s.mode != ScanMode.booklet) return false;
      case SessionModeFilter.table:
        if (s.mode != ScanMode.table) return false;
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
      case SessionSortOption.highestProgress:
        return b.progress.compareTo(a.progress);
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
  int _tabIndex = 0; // 0 = Search & Proofs, 1 = Sessions & Excel
  MarksFilterState _marksFilter = MarksFilterState.empty;
  SessionsFilterState _sessionsFilter = SessionsFilterState.empty;
  int _reloadTick = 0;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  int get _activeFilterCount => _tabIndex == 0
      ? _marksFilter.activeCount
      : _sessionsFilter.activeCount;

  Future<void> _openFilterDrawer() async {
    if (_tabIndex == 0) {
      await _openMarksFilterDrawer();
    } else {
      await _openSessionsFilterDrawer();
    }
  }

  Future<void> _openMarksFilterDrawer() async {
    final storage = ref.read(storageRepositoryProvider);
    final allResults = await storage.searchResults(_query);
    if (!mounted) return;

    final ws = ref.read(workspaceProvider);
    final passMarks =
        ws.subjects.isNotEmpty ? ws.subjects.first.passMarks : 40.0;
    final availableCols = {
      for (final r in allResults) r.targetColumn.toUpperCase(),
    }.toList()
      ..sort();

    var draft = _marksFilter;
    final applied = await showTopPullDownDrawer<MarksFilterState>(
      context: context,
      builder: (drawerCtx) {
        final l10n = AppLocalizations.of(drawerCtx);
        final scheme = Theme.of(drawerCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDrawerState) {
            final matchCount = applyMarksFilter(
              allResults,
              draft,
              passMarks: passMarks,
            ).length;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header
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
                              '$matchCount of ${allResults.length} records matching',
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (draft.activeCount > 0)
                        TextButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setDrawerState(() => draft = MarksFilterState.empty);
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
                // Scrollable Filter Sections
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AppTheme.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _DrawerSectionLabel(
                          icon: Icons.verified_outlined,
                          title: 'Verification & Review Status',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: MarkReviewFilter.values.map((f) {
                            final selected = draft.reviewFilter == f;
                            return ChoiceChip(
                              label: Text(f.label),
                              selected: selected,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(reviewFilter: f),
                                );
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: AppTheme.s16),
                        const _DrawerSectionLabel(
                          icon: Icons.grading_rounded,
                          title: 'Mark & Attendance Result',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: MarkResultFilter.values.map((f) {
                            final selected = draft.resultFilter == f;
                            return ChoiceChip(
                              label: Text(f.label),
                              selected: selected,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setDrawerState(
                                  () => draft = draft.copyWith(resultFilter: f),
                                );
                              },
                            );
                          }).toList(),
                        ),
                        if (availableCols.isNotEmpty) ...[
                          const SizedBox(height: AppTheme.s16),
                          const _DrawerSectionLabel(
                            icon: Icons.view_column_outlined,
                            title: 'Target Excel Column',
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
                          title: 'Sort Records By',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: MarkSortOption.values.map((s) {
                            final selected = draft.sortOption == s;
                            return ChoiceChip(
                              label: Text(s.label),
                              selected: selected,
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
                    4,
                  ),
                  child: Row(
                    children: [
                      if (draft.activeCount > 0) ...[
                        OutlinedButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            Navigator.of(ctx).pop(MarksFilterState.empty);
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
            );
          },
        );
      },
    );

    if (applied != null && mounted) {
      setState(() => _marksFilter = applied);
    }
  }

  Future<void> _openSessionsFilterDrawer() async {
    final sessions = ref.read(workspaceProvider).sessions;
    var draft = _sessionsFilter;
    final applied = await showTopPullDownDrawer<SessionsFilterState>(
      context: context,
      builder: (drawerCtx) {
        final l10n = AppLocalizations.of(drawerCtx);
        final scheme = Theme.of(drawerCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDrawerState) {
            final matchCount =
                applySessionsFilter(sessions, draft, _query).length;

            return Column(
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
                              'Filter & Sort Sessions',
                              style: Theme.of(ctx).textTheme.titleLarge,
                            ),
                            Text(
                              '$matchCount of ${sessions.length} sessions matching',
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
                          title: 'Sort Sessions By',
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
                    4,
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
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppTheme.s8),
            child: Badge(
              isLabelVisible: activeCount > 0,
              label: Text('$activeCount'),
              child: IconButton.filledTonal(
                key: const ValueKey('files_appbar_filter_button'),
                tooltip: l10n.t('filter_options'),
                onPressed: _openFilterDrawer,
                icon: const Icon(Icons.tune_rounded),
              ),
            ),
          ),
        ],
      ),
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
                          minimumSize: const Size(52, 52),
                          backgroundColor: activeCount > 0
                              ? scheme.primary.withValues(alpha: 0.16)
                              : null,
                        ),
                        onPressed: _openFilterDrawer,
                        icon: Icon(
                          Icons.filter_list_rounded,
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
                    onSelectionChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _tabIndex = v.first);
                    },
                  ),
                ),
                const SizedBox(height: AppTheme.s8),
                _QuickFilterStrip(
                  tabIndex: _tabIndex,
                  marksFilter: _marksFilter,
                  sessionsFilter: _sessionsFilter,
                  onOpenDrawer: _openFilterDrawer,
                  onUpdateMarksFilter: (next) {
                    HapticFeedback.selectionClick();
                    setState(() => _marksFilter = next);
                  },
                  onUpdateSessionsFilter: (next) {
                    HapticFeedback.selectionClick();
                    setState(() => _sessionsFilter = next);
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: _tabIndex == 0
                ? _SmartSearchResultsList(
                    query: _query,
                    filter: _marksFilter,
                    reloadTick: _reloadTick,
                    onResetFilters: () => setState(() {
                      _query = '';
                      _searchCtrl.clear();
                      _marksFilter = MarksFilterState.empty;
                    }),
                    onMutated: () => setState(() => _reloadTick++),
                  )
                : _SessionsAndExcelTab(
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

class _QuickFilterStrip extends StatelessWidget {
  final int tabIndex;
  final MarksFilterState marksFilter;
  final SessionsFilterState sessionsFilter;
  final VoidCallback onOpenDrawer;
  final ValueChanged<MarksFilterState> onUpdateMarksFilter;
  final ValueChanged<SessionsFilterState> onUpdateSessionsFilter;

  const _QuickFilterStrip({
    required this.tabIndex,
    required this.marksFilter,
    required this.sessionsFilter,
    required this.onOpenDrawer,
    required this.onUpdateMarksFilter,
    required this.onUpdateSessionsFilter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final activeCount =
        tabIndex == 0 ? marksFilter.activeCount : sessionsFilter.activeCount;

    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          ActionChip(
            avatar: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: activeCount > 0 ? scheme.primary : null,
            ),
            backgroundColor: activeCount > 0
                ? scheme.primary.withValues(alpha: 0.12)
                : null,
            label: Text(
              activeCount > 0
                  ? '${l10n.t('filter_options')} ($activeCount)'
                  : l10n.t('filter_options'),
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: activeCount > 0 ? scheme.primary : null,
              ),
            ),
            onPressed: onOpenDrawer,
          ),
          const SizedBox(width: 6),
          if (tabIndex == 0) ...[
            FilterChip(
              label: Text(l10n.t('needs_review')),
              selected: marksFilter.reviewFilter == MarkReviewFilter.needsReview,
              onSelected: (v) => onUpdateMarksFilter(
                marksFilter.copyWith(
                  reviewFilter:
                      v ? MarkReviewFilter.needsReview : MarkReviewFilter.all,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: Text(l10n.t('low_confidence')),
              selected:
                  marksFilter.reviewFilter == MarkReviewFilter.lowConfidence,
              onSelected: (v) => onUpdateMarksFilter(
                marksFilter.copyWith(
                  reviewFilter:
                      v ? MarkReviewFilter.lowConfidence : MarkReviewFilter.all,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: const Text('Absent (AB)'),
              selected: marksFilter.resultFilter == MarkResultFilter.absent,
              onSelected: (v) => onUpdateMarksFilter(
                marksFilter.copyWith(
                  resultFilter:
                      v ? MarkResultFilter.absent : MarkResultFilter.all,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: const Text('Fail (<40)'),
              selected: marksFilter.resultFilter == MarkResultFilter.fail,
              onSelected: (v) => onUpdateMarksFilter(
                marksFilter.copyWith(
                  resultFilter:
                      v ? MarkResultFilter.fail : MarkResultFilter.all,
                ),
              ),
            ),
          ] else ...[
            FilterChip(
              label: const Text('Booklet'),
              selected: sessionsFilter.modeFilter == SessionModeFilter.booklet,
              onSelected: (v) => onUpdateSessionsFilter(
                sessionsFilter.copyWith(
                  modeFilter:
                      v ? SessionModeFilter.booklet : SessionModeFilter.all,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: const Text('Table'),
              selected: sessionsFilter.modeFilter == SessionModeFilter.table,
              onSelected: (v) => onUpdateSessionsFilter(
                sessionsFilter.copyWith(
                  modeFilter:
                      v ? SessionModeFilter.table : SessionModeFilter.all,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: const Text('Offline Saved'),
              selected:
                  sessionsFilter.syncFilter == SessionSyncFilter.offlineSaved,
              onSelected: (v) => onUpdateSessionsFilter(
                sessionsFilter.copyWith(
                  syncFilter: v
                      ? SessionSyncFilter.offlineSaved
                      : SessionSyncFilter.all,
                ),
              ),
            ),
          ],
          if (activeCount > 0) ...[
            const SizedBox(width: 6),
            ActionChip(
              avatar: const Icon(Icons.close_rounded, size: 16),
              label: Text(l10n.t('clear_all')),
              onPressed: () {
                if (tabIndex == 0) {
                  onUpdateMarksFilter(MarksFilterState.empty);
                } else {
                  onUpdateSessionsFilter(SessionsFilterState.empty);
                }
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _SmartSearchResultsList extends ConsumerWidget {
  final String query;
  final MarksFilterState filter;
  final int reloadTick;
  final VoidCallback onResetFilters;
  final VoidCallback onMutated;

  const _SmartSearchResultsList({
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
    final passMarks =
        ws.subjects.isNotEmpty ? ws.subjects.first.passMarks : 40.0;

    return FutureBuilder<List<ScanResult>>(
      key: ValueKey('results_${query}_${ws.activeSessionResults.length}_$reloadTick'),
      future: storage.searchResults(query),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rawResults = snapshot.data!;
        final results = applyMarksFilter(
          rawResults,
          filter,
          passMarks: passMarks,
        );

        if (results.isEmpty) {
          return RefreshIndicator(
            onRefresh: () async {
              await ref.read(workspaceProvider.notifier).loadAll();
              onMutated();
            },
            child: ListView(
              children: [
                SizedBox(
                  height: 360,
                  child: EmptyStateView(
                    icon: Icons.manage_search_rounded,
                    title: rawResults.isEmpty
                        ? 'No Matching Records'
                        : 'No Records Match Filters',
                    subtitle: rawResults.isEmpty
                        ? 'Try searching by Register Number (24CS001) or student name.'
                        : 'Adjust or clear your active filters in the pull-down drawer.',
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
                  await ref
                      .read(workspaceProvider.notifier)
                      .deleteResultAndUndo(r);
                  onMutated();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Removed ${r.registerNumber} mark'),
                      ),
                    );
                  }
                },
                child: SmartCard(
                  onTap: () => _showProofSheet(context, ref, r),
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
                        style: Theme.of(context)
                            .textTheme
                            .headlineMedium
                            ?.copyWith(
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
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        result.registerNumber,
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                      Text(
                        result.studentName,
                        style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                              color: Theme.of(ctx)
                                  .colorScheme
                                  .onSurface
                                  .withValues(alpha: 0.7),
                            ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: (result.hasLowConfidenceDigits
                            ? AppTheme.danger
                            : AppTheme.primary)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    result.confirmedValue,
                    style: Theme.of(ctx).textTheme.headlineMedium?.copyWith(
                          color: result.hasLowConfidenceDigits
                              ? AppTheme.danger
                              : AppTheme.primary,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s16),
            if (result.croppedImagePath.isNotEmpty)
              FutureBuilder<Uint8List?>(
                future: ref
                    .read(imageProcessingServiceProvider)
                    .loadProofImage(result.croppedImagePath),
                builder: (context, snap) {
                  if (snap.hasData && snap.data != null) {
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        snap.data!,
                        width: double.infinity,
                        height: 180,
                        fit: BoxFit.contain,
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
                label: 'Sample / Table Proof Record',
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
                      'Excel Row ${result.excelRowIndex ?? '-'} • Col ${result.targetColumn}',
                  color: AppTheme.primary,
                  icon: Icons.table_rows_outlined,
                ),
                StatusPill(
                  label: 'Confidence ${(result.overallConfidence * 100).round()}%',
                  color: result.hasLowConfidenceDigits
                      ? AppTheme.danger
                      : AppTheme.accent,
                  icon: Icons.verified_outlined,
                ),
                StatusPill(
                  label: result.isEncryptedProof
                      ? 'AES-256 Encrypted'
                      : 'Unencrypted',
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
  final String query;
  final SessionsFilterState filter;
  final VoidCallback onResetFilters;

  const _SessionsAndExcelTab({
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
                      Expanded(
                        child: Text(
                          'Active Workbook: ${preview.fileName}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Preview Rows',
                        onPressed: () =>
                            showExcelWorkbookPreviewSheet(context, preview),
                        icon: const Icon(Icons.visibility_outlined),
                      ),
                      IconButton(
                        tooltip: 'Export CSV',
                        onPressed: ws.activeSession == null
                            ? null
                            : () async {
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
                              },
                        icon: const Icon(Icons.table_rows_outlined),
                      ),
                      IconButton(
                        tooltip: 'Share Workbook',
                        onPressed: () async {
                          final f = File(preview.filePath);
                          if (!await f.exists()) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Workbook file not found on disk yet.',
                                  ),
                                ),
                              );
                            }
                            return;
                          }
                          await SharePlus.instance.share(
                            ShareParams(
                              files: [XFile(preview.filePath)],
                              text: '${preview.fileName} (${preview.activeSheet})',
                            ),
                          );
                        },
                        icon: const Icon(Icons.share_outlined),
                      ),
                    ],
                  ),
                  if (googleCfg != null) ...[
                    const SizedBox(height: 6),
                    StatusPill(
                      label:
                          'Google Excel • ${googleCfg.googleEmail}${googleCfg.isOfflineMirror ? ' (Offline Mirror)' : ''}',
                      color: AppTheme.accent,
                      icon: Icons.cloud_done_outlined,
                    ),
                  ],
                  if (policy != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: StatusPill(
                            label:
                                '${policy.accessMode.label} • Owner: ${policy.ownerName}',
                            color: switch (policy.accessMode) {
                              SheetAccessMode.edit => AppTheme.primary,
                              SheetAccessMode.viewOnly => AppTheme.warning,
                              SheetAccessMode.restricted => AppTheme.danger,
                            },
                            icon: policy.accessMode == SheetAccessMode.edit
                                ? Icons.edit_outlined
                                : Icons.lock_outline_rounded,
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: () => showSheetAccessDialog(context, ref),
                          icon: const Icon(
                            Icons.admin_panel_settings_outlined,
                            size: 18,
                          ),
                          label: const Text('Manage'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    'Sheet: ${preview.activeSheet} (${preview.sheetNames.length} tabs) • '
                    '${preview.registerToRowIndex.length} students • '
                    'Reg Col ${preview.registerColumnLetter}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: preview.headers
                        .where((h) => h.trim().isNotEmpty)
                        .take(12)
                        .map((h) => StatusPill(label: h, color: AppTheme.primary))
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                ] else ...[
                  Text(
                    'No Excel Workbook Loaded',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Upload your college .xlsx or .csv mark sheet to match register numbers and save scanned marks directly.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                ],
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: () => pickAndUploadExcelWorkbook(
                      context,
                      ref,
                      activateOnCurrentSession: true,
                    ),
                    icon: const Icon(Icons.upload_file_rounded),
                    label: const Text('Upload Excel Workbook (.xlsx / .csv)'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await ref
                            .read(permissionServiceProvider)
                            .ensureStoragePermission();
                        final picked = await FilePicker.pickFile(
                          type: FileType.any,
                        );
                        if (picked == null) return;
                        final pickedBytes = await picked
                            .readAsBytes()
                            .catchError((_) => Uint8List(0));
                        final count = await ref
                            .read(workspaceProvider.notifier)
                            .importStudentsFromFile(
                              picked.path,
                              bytes:
                                  pickedBytes.isNotEmpty ? pickedBytes : null,
                              fileName: picked.name,
                            );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: count > 0
                                ? AppTheme.accent
                                : AppTheme.warning,
                            content: Text(
                              count > 0
                                  ? 'Imported $count students into offline roster.'
                                  : 'No student register numbers found in selected file.',
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: AppTheme.danger,
                            content: Text('Could not import roster: $e'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.group_add_outlined),
                    label: const Text('Import Student Roster (.xlsx / .csv)'),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => showGoogleDrivePickerSheet(context, ref),
                        icon: const Icon(Icons.add_to_drive_rounded),
                        label: Text(
                          ws.googleAccount != null
                              ? 'Drive Sheets'
                              : 'Google Sign-In',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          try {
                            await ref
                                .read(workspaceProvider.notifier)
                                .syncActiveWorkbookToGoogleDrive();
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                backgroundColor: AppTheme.accent,
                                content: Text(
                                  'Excel & encrypted backup synced to Google Drive!',
                                ),
                              ),
                            );
                          } catch (e) {
                            if (!context.mounted) return;
                            await showGoogleDrivePickerSheet(context, ref);
                          }
                        },
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: const Text('Sync to Drive'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),
          if (filteredSessions.isEmpty)
            EmptyStateView(
              icon: Icons.folder_off_outlined,
              title: 'No Matching Sessions',
              subtitle: 'Clear your session search or pull-down filter.',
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
              (s) => Padding(
                padding: const EdgeInsets.only(bottom: AppTheme.s8),
                child: SmartCard(
                  onTap: () async {
                    HapticFeedback.selectionClick();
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
      ),
    );
  }
}
