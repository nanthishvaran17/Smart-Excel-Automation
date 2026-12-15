import 'dart:io';

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_automation_service.dart';
import '../../data/services/excel_service.dart';
import '../../domain/entities/governance.dart';
import '../providers/app_providers.dart';
import 'excel_preview_sheet.dart';

String _colLabel(ExcelWorkbookPreview preview, int idx) {
  final ltr = ExcelService.indexToColumnLetter(idx);
  final h = idx < preview.headers.length ? preview.headers[idx].trim() : '';
  return h.isEmpty ? 'Col $ltr' : '$ltr • $h';
}

int _effectiveColCount(ExcelWorkbookPreview preview) {
  if (preview.headers.isNotEmpty) return preview.headers.length;
  if (preview.sampleRows.isNotEmpty) return preview.sampleRows.first.length;
  return 0;
}

// -----------------------------------------------------------------------------
// #1 Auto-Formula & Calculated Column Sheet
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showFormulaToolsSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview preview,
) {
  final colCount = _effectiveColCount(preview);
  if (colCount == 0) return Future.value(null);

  final autoSvc = ref.read(excelAutomationServiceProvider);
  final summaries = autoSvc.computeColumnSummaries(preview);
  final selectedNumericCols = <int>{
    for (final s in summaries)
      if (s.hasNumericData) s.colIndex,
  };
  if (selectedNumericCols.isEmpty && colCount > 1) {
    selectedNumericCols.add(colCount - 1);
  }

  var tab = 0;
  var summaryKind = FormulaSummaryKind.sum;
  var calcOp = CalculatedColumnFormula.multiply;
  var colA = summaries.indexWhere((s) => s.hasNumericData);
  if (colA == -1) colA = 0;
  var colB = (colA + 1 < colCount) ? colA + 1 : 0;
  final newHeaderCtrl = TextEditingController(text: 'Calculated');
  final gstCtrl = TextEditingController(text: '18');
  var busy = false;

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.82),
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
                  const Icon(Icons.functions_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Excel Formulas & Auto-Sum',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Total Row')),
                    ButtonSegment(value: 1, label: Text('Calc Column')),
                  ],
                  selected: {tab},
                  onSelectionChanged: busy
                      ? null
                      : (v) => setS(() {
                            tab = v.first;
                          }),
                ),
              ),
              const SizedBox(height: 12),
              if (tab == 0) ...[
                Text(
                  'Formula Function',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: FormulaSummaryKind.values
                      .map(
                        (k) => ChoiceChip(
                          label: Text('=${k.excelFunction}(...)'),
                          selected: summaryKind == k,
                          onSelected: busy
                              ? null
                              : (_) => setS(() => summaryKind = k),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                Text(
                  'Apply To Columns',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: List.generate(colCount, (c) {
                    return FilterChip(
                      label: Text(_colLabel(preview, c)),
                      selected: selectedNumericCols.contains(c),
                      onSelected: busy
                          ? null
                          : (v) => setS(() {
                                if (v) {
                                  selectedNumericCols.add(c);
                                } else {
                                  selectedNumericCols.remove(c);
                                }
                              }),
                    );
                  }),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy || selectedNumericCols.isEmpty
                        ? null
                        : () async {
                            setS(() => busy = true);
                            try {
                              final updated = await ref
                                  .read(workspaceProvider.notifier)
                                  .applyFormulaTotalRow(
                                    numericColumnIndices:
                                        selectedNumericCols.toList()..sort(),
                                    kind: summaryKind,
                                  );
                              if (ctx.mounted) Navigator.pop(ctx, updated);
                            } catch (e) {
                              setS(() => busy = false);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.danger,
                                    content: Text('$e'),
                                  ),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.calculate_outlined),
                    label: Text(
                      busy
                          ? 'Applying...'
                          : 'Append =${summaryKind.excelFunction} Row',
                    ),
                  ),
                ),
              ] else ...[
                TextField(
                  controller: newHeaderCtrl,
                  decoration: const InputDecoration(
                    labelText: 'New Column Header (e.g. Amount, GST, Balance)',
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: CalculatedColumnFormula.values
                      .map(
                        (op) => ChoiceChip(
                          label: Text(op.label),
                          selected: calcOp == op,
                          onSelected: busy ? null : (_) => setS(() => calcOp = op),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: colA,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Column A'),
                  items: List.generate(
                    colCount,
                    (i) => DropdownMenuItem(
                      value: i,
                      child: Text(
                        _colLabel(preview, i),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  onChanged: busy ? null : (v) => setS(() => colA = v ?? 0),
                ),
                const SizedBox(height: 10),
                if (calcOp == CalculatedColumnFormula.gstPercent)
                  TextField(
                    controller: gstCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Tax / GST % (e.g. 18)',
                    ),
                  )
                else
                  DropdownButtonFormField<int>(
                    initialValue: colB,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Column B'),
                    items: List.generate(
                      colCount,
                      (i) => DropdownMenuItem(
                        value: i,
                        child: Text(
                          _colLabel(preview, i),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    onChanged: busy ? null : (v) => setS(() => colB = v ?? 0),
                  ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            setS(() => busy = true);
                            try {
                              final rate = double.tryParse(gstCtrl.text.trim()) ?? 18;
                              final updated = await ref
                                  .read(workspaceProvider.notifier)
                                  .addCalculatedFormulaColumn(
                                    newColumnHeader: newHeaderCtrl.text,
                                    operation: calcOp,
                                    colAIndex: colA,
                                    colBIndex: colB,
                                    taxPercent: rate,
                                  );
                              if (ctx.mounted) Navigator.pop(ctx, updated);
                            } catch (e) {
                              setS(() => busy = false);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.danger,
                                    content: Text('$e'),
                                  ),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.add_chart_rounded),
                    label: Text(busy ? 'Adding...' : 'Add Formula Column'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  ).whenComplete(() {
    newHeaderCtrl.dispose();
    gstCtrl.dispose();
  });
}

// -----------------------------------------------------------------------------
// #2 Magic Clean (Deduplicate, Trim, Dates, Currency, Split)
// -----------------------------------------------------------------------------

Future<MagicCleanResult?> showMagicCleanSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview preview,
) {
  final colCount = _effectiveColCount(preview);
  var removeDupes = true;
  var trimSpaces = true;
  var normDates = true;
  var cleanNumbers = true;
  var caseMode = CleanTextCase.none;
  int? splitCol;
  final splitDelimCtrl = TextEditingController(text: '-');
  var busy = false;

  return showMobileBottomSheet<MagicCleanResult?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.84),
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
                  const Icon(Icons.cleaning_services_rounded, color: AppTheme.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Magic Clean & Deduplicate',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Remove Duplicate Rows'),
                subtitle: const Text('Keep first occurrence, drop exact repeats'),
                value: removeDupes,
                onChanged: busy ? null : (v) => setS(() => removeDupes = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Trim Extra Spaces'),
                value: trimSpaces,
                onChanged: busy ? null : (v) => setS(() => trimSpaces = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Standardize Dates (YYYY-MM-DD)'),
                value: normDates,
                onChanged: busy ? null : (v) => setS(() => normDates = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Strip ₹ / \$ / Commas in Numbers'),
                value: cleanNumbers,
                onChanged: busy ? null : (v) => setS(() => cleanNumbers = v),
              ),
              const SizedBox(height: 6),
              Text('Text Case', style: Theme.of(ctx).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: CleanTextCase.values
                    .map(
                      (c) => ChoiceChip(
                        label: Text(c.label),
                        selected: caseMode == c,
                        onSelected: busy ? null : (_) => setS(() => caseMode = c),
                      ),
                    )
                    .toList(),
              ),
              if (colCount > 0) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: splitCol,
                  decoration: const InputDecoration(
                    labelText: 'Optional: Split Column Into 2',
                  ),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Do not split'),
                    ),
                    ...List.generate(
                      colCount,
                      (i) => DropdownMenuItem<int?>(
                        value: i,
                        child: Text(_colLabel(preview, i)),
                      ),
                    ),
                  ],
                  onChanged: busy ? null : (v) => setS(() => splitCol = v),
                ),
                if (splitCol != null) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: splitDelimCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Split Delimiter (e.g. -, :, ,)',
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          setS(() => busy = true);
                          try {
                            final res = await ref
                                .read(workspaceProvider.notifier)
                                .runMagicClean(
                                  removeDuplicates: removeDupes,
                                  trimWhitespace: trimSpaces,
                                  caseMode: caseMode,
                                  normalizeDatesIso: normDates,
                                  stripCurrencyFromNumbers: cleanNumbers,
                                  splitColumnIndex: splitCol,
                                  splitDelimiter: splitDelimCtrl.text,
                                );
                            if (ctx.mounted) Navigator.pop(ctx, res);
                          } catch (e) {
                            setS(() => busy = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  backgroundColor: AppTheme.danger,
                                  content: Text('$e'),
                                ),
                              );
                            }
                          }
                        },
                  icon: const Icon(Icons.auto_fix_high_rounded),
                  label: Text(busy ? 'Cleaning...' : 'Clean Sheet Now'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  ).whenComplete(splitDelimCtrl.dispose);
}

// -----------------------------------------------------------------------------
// #6 Bulk Column Fill & Find/Replace
// -----------------------------------------------------------------------------

Future<({int affectedCells, ExcelWorkbookPreview preview})?>
    showBulkFillAndReplaceSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview preview, {
  BulkColumnAction initialAction = BulkColumnAction.findAndReplace,
  String initialFindText = '',
  void Function(String findQuery)? onHighlightMatches,
}) {
  final colCount = _effectiveColCount(preview);
  if (colCount == 0) return Future.value(null);

  var colIdx = initialAction == BulkColumnAction.findAndReplace ? -1 : 0;
  var action = initialAction;
  var caseSensitive = false;
  final fillCtrl = TextEditingController();
  final findCtrl = TextEditingController(text: initialFindText);
  final replaceCtrl = TextEditingController();
  var busy = false;

  int countMatches() {
    final q = findCtrl.text;
    if (q.isEmpty) return 0;
    final pat = RegExp(RegExp.escape(q), caseSensitive: caseSensitive);
    var matches = 0;
    for (final row in preview.sampleRows) {
      final cols = colIdx < 0 ? List<int>.generate(row.length, (i) => i) : [colIdx];
      for (final c in cols) {
        if (c < row.length && pat.hasMatch(row[c])) {
          matches++;
        }
      }
    }
    return matches;
  }

  return showMobileBottomSheet<
      ({int affectedCells, ExcelWorkbookPreview preview})?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final matchCount =
            action == BulkColumnAction.findAndReplace ? countMatches() : 0;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s8,
              AppTheme.s16,
              MediaQuery.viewInsetsOf(ctx).bottom + AppTheme.s24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Row(
                children: [
                  const Icon(Icons.find_replace_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Find, Replace & Bulk Fill',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: BulkColumnAction.values
                    .map(
                      (a) => ChoiceChip(
                        label: Text(a.label),
                        selected: action == a,
                        onSelected: busy
                            ? null
                            : (_) => setS(() {
                                  action = a;
                                  if (a != BulkColumnAction.findAndReplace &&
                                      colIdx < 0) {
                                    colIdx = 0;
                                  }
                                }),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: colIdx,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Target Scope'),
                items: [
                  if (action == BulkColumnAction.findAndReplace)
                    const DropdownMenuItem<int>(
                      value: -1,
                      child: Text(
                        'All Columns (Whole Sheet)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ...List.generate(
                    colCount,
                    (i) => DropdownMenuItem(
                      value: i,
                      child: Text(
                        _colLabel(preview, i),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: busy ? null : (v) => setS(() => colIdx = v ?? 0),
              ),
              const SizedBox(height: 12),
              if (action == BulkColumnAction.fillBlanks)
                TextField(
                  controller: fillCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Value to fill into blank cells (e.g. Paid, N/A)',
                  ),
                ),
              if (action == BulkColumnAction.findAndReplace) ...[
                TextField(
                  controller: findCtrl,
                  onChanged: (_) => setS(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Find text or number',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: replaceCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Replace with',
                    prefixIcon: Icon(Icons.edit_rounded),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilterChip(
                      label: const Text('Match case (Aa)'),
                      selected: caseSensitive,
                      onSelected: busy
                          ? null
                          : (v) => setS(() => caseSensitive = v),
                    ),
                    const Spacer(),
                    if (findCtrl.text.isNotEmpty)
                      StatusPill(
                        label:
                            '$matchCount ${matchCount == 1 ? 'match' : 'matches'}',
                        color: matchCount > 0 ? AppTheme.accent : AppTheme.warning,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  if (action == BulkColumnAction.findAndReplace &&
                      onHighlightMatches != null) ...[
                    Expanded(
                      flex: 2,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 12,
                          ),
                        ),
                        onPressed: busy || findCtrl.text.trim().isEmpty
                            ? null
                            : () {
                                final q = findCtrl.text.trim();
                                Navigator.pop(ctx);
                                onHighlightMatches(q);
                              },
                        icon: const Icon(Icons.highlight_rounded, size: 17),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Highlight',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    flex: 3,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed: busy ||
                              (action == BulkColumnAction.findAndReplace &&
                                  findCtrl.text.isEmpty)
                          ? null
                          : () async {
                              setS(() => busy = true);
                              try {
                                final res = await ref
                                    .read(workspaceProvider.notifier)
                                    .runBulkColumnTransform(
                                      columnIndex: colIdx,
                                      action: action,
                                      fillValue: fillCtrl.text,
                                      findText: findCtrl.text,
                                      replaceText: replaceCtrl.text,
                                      caseSensitive: caseSensitive,
                                    );
                                if (ctx.mounted) Navigator.pop(ctx, res);
                              } catch (e) {
                                setS(() => busy = false);
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      backgroundColor: AppTheme.danger,
                                      content: Text('$e'),
                                    ),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.done_all_rounded, size: 18),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          busy
                              ? 'Applying...'
                              : (action == BulkColumnAction.findAndReplace
                                  ? 'Replace All'
                                  : 'Apply'),
                          maxLines: 1,
                          softWrap: false,
                        ),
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
  ).whenComplete(() {
    fillCtrl.dispose();
    findCtrl.dispose();
    replaceCtrl.dispose();
  });
}

// -----------------------------------------------------------------------------
// #9 Instant Mobile Pivot & Summary Tab
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showPivotInsightsSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview preview,
) {
  final colCount = _effectiveColCount(preview);
  if (colCount == 0) return Future.value(null);

  final autoSvc = ref.read(excelAutomationServiceProvider);
  final summaries = autoSvc.computeColumnSummaries(preview);
  var groupCol = summaries.indexWhere((s) => !s.hasNumericData);
  if (groupCol == -1) groupCol = 0;
  var valCol = summaries.indexWhere((s) => s.hasNumericData);
  if (valCol == -1) valCol = colCount > 1 ? 1 : 0;
  var busy = false;

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final pivot = autoSvc.buildPivotSummary(
          preview,
          groupColIndex: groupCol,
          valueColIndex: valCol,
        );
        final maxSum = pivot.buckets.isEmpty
            ? 1.0
            : pivot.buckets
                .map((b) => b.sum.abs())
                .reduce((a, b) => a > b ? a : b)
                .clamp(1.0, double.infinity);

        return ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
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
                    const Icon(Icons.bar_chart_rounded, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Mobile Pivot & Insights',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: busy ? null : () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: groupCol,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Group By'),
                        items: List.generate(
                          colCount,
                          (i) => DropdownMenuItem(
                            value: i,
                            child: Text(
                              _colLabel(preview, i),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        onChanged:
                            busy ? null : (v) => setS(() => groupCol = v ?? 0),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: valCol,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Sum Value'),
                        items: List.generate(
                          colCount,
                          (i) => DropdownMenuItem(
                            value: i,
                            child: Text(
                              _colLabel(preview, i),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        onChanged:
                            busy ? null : (v) => setS(() => valCol = v ?? 0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SmartCard(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Grand Total (${pivot.buckets.length} groups)',
                        style: Theme.of(ctx).textTheme.titleSmall,
                      ),
                      Text(
                        ExcelAutomationService.formatCompactNumber(
                          pivot.grandTotal,
                        ),
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              color: AppTheme.accent,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                for (final b in pivot.buckets.take(15))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${b.category} (${b.rowCount})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx).textTheme.bodyMedium,
                              ),
                            ),
                            Text(
                              ExcelAutomationService.formatCompactNumber(b.sum),
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: (b.sum.abs() / maxSum).clamp(0.03, 1.0),
                            minHeight: 7,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy || pivot.buckets.isEmpty
                        ? null
                        : () async {
                            setS(() => busy = true);
                            try {
                              final updated = await ref
                                  .read(workspaceProvider.notifier)
                                  .savePivotSummaryTab(pivot);
                              if (ctx.mounted) Navigator.pop(ctx, updated);
                            } catch (e) {
                              setS(() => busy = false);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.danger,
                                    content: Text('$e'),
                                  ),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.tab_rounded),
                    label: Text(
                      busy ? 'Saving Tab...' : 'Save Pivot as Summary Tab',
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
}

const String _xlsxMimeType =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// Flushes latest edits & [formatting] to disk and dispatches a fresh `.xlsx`
/// share copy with explicit MIME type so Android/WhatsApp never sends stale data.
Future<void> dispatchExcelXlsxShare({
  required BuildContext context,
  required WidgetRef ref,
  required ExcelWorkbookPreview preview,
  ExcelFormattingOptions? formatting,
  SheetAccessMode? accessMode,
  String? extraShareLink,
}) async {
  final ws = ref.read(workspaceProvider);
  final latestPreview = ws.excelPreview;
  final active = (latestPreview != null &&
          latestPreview.filePath == preview.filePath)
      ? latestPreview
      : preview;
  final excelSvc = ref.read(excelServiceProvider);
  final sharePath = await excelSvc.prepareFreshShareCopy(
    filePath: active.filePath,
    sheetName: active.activeSheet,
    formatting: formatting ?? ref.read(appSettingsProvider).excelFormatting,
  );
  final fileName = p.basename(sharePath);
  final effectiveMode = accessMode ?? ws.activeSheetPolicy?.accessMode;
  final accessTag =
      effectiveMode != null ? ' • Access: ${effectiveMode.label}' : '';
  final linkLine = (extraShareLink != null && extraShareLink.trim().isNotEmpty)
      ? '\nGoogle Sheet Link: ${extraShareLink.trim()}'
      : '';
  await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile(
          sharePath,
          mimeType: _xlsxMimeType,
          name: fileName,
        ),
      ],
      subject: fileName,
      text: '$fileName (${active.activeSheet}$accessTag)$linkLine',
    ),
  );
}

List<String> _parseShareEmails(String raw) {
  return raw
      .split(RegExp(r'[,;\s]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
}

/// Clean Share `.xlsx` + Access Permission sheet allowing quick access
/// (`Edit Access`, `View Only`, `Restricted`), Google Sheet link sharing, and
/// Font / Font Size customization before exporting a fresh flushed `.xlsx`.
Future<ExcelWorkbookPreview?> shareExcelWorkbookSheet(
  BuildContext context,
  WidgetRef ref, {
  required ExcelWorkbookPreview preview,
}) {
  final wsInit = ref.read(workspaceProvider);
  final authUser = ref.read(authProvider).user;
  final initPolicy = wsInit.activeSheetPolicy;
  final canManage = initPolicy?.canManagePolicy(
        authUser,
        activeGoogleEmail: wsInit.googleAccount?.email,
      ) ??
      true;

  var draft = ref.read(appSettingsProvider).excelFormatting;
  var accessMode = initPolicy?.accessMode ?? SheetAccessMode.edit;
  final editorsCtrl = TextEditingController(
    text: (initPolicy?.allowedEditorEmails ?? const []).join(', '),
  );
  final googleCfg = wsInit.googleExcelConfig;
  final isLinked =
      googleCfg != null && googleCfg.localMirrorPath == preview.filePath;
  var includeGoogleLink = isLinked;
  String? copiedLinkUrl = isLinked ? googleCfg.sheetUrl : null;
  String? linkStatusBanner;
  var busy = false;
  var linkBusy = false;

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final scheme = Theme.of(ctx).colorScheme;
        final isNowLinked = isLinked || copiedLinkUrl != null;
        final modeHint = switch (accessMode) {
          SheetAccessMode.edit =>
            'Recipients can open and edit rows or cells (Google link = Editor).',
          SheetAccessMode.viewOnly =>
            'Opens read-only in preview & Google Drive link (Anyone with link: View Only).',
          SheetAccessMode.restricted =>
            'Locked to Sheet Owner and the approved editor emails below.',
        };
        return ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.86),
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
                    const Icon(Icons.share_rounded, color: AppTheme.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Share Excel (.xlsx)',
                            style: Theme.of(ctx).textTheme.titleLarge,
                          ),
                          Text(
                            '${preview.fileName} • ${preview.activeSheet} (${preview.totalDataRows} rows)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: busy ? null : () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Font Family (${ExcelFormattingOptions.fontPresets.length} Fonts)',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ExcelFormattingOptions.fontPresets
                      .map(
                        (f) => ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            f,
                            style: AppTheme.excelTextStyleFor(f, fontSize: 12.5),
                          ),
                          selected: draft.fontFamily == f,
                          onSelected: busy
                              ? null
                              : (_) => setS(
                                    () => draft = draft.copyWith(fontFamily: f),
                                  ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Text Size (${draft.dataFontSize} pt)',
                        style: Theme.of(ctx).textTheme.titleSmall,
                      ),
                    ),
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: (busy || draft.dataFontSize <= 6)
                          ? null
                          : () => setS(
                                () => draft = draft.copyWith(
                                  dataFontSize: draft.dataFontSize - 1,
                                  headerFontSize: draft.dataFontSize - 1,
                                ),
                              ),
                      icon: const Icon(Icons.remove_rounded, size: 17),
                    ),
                    const SizedBox(width: 4),
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: (busy || draft.dataFontSize >= 72)
                          ? null
                          : () => setS(
                                () => draft = draft.copyWith(
                                  dataFontSize: draft.dataFontSize + 1,
                                  headerFontSize: draft.dataFontSize + 1,
                                ),
                              ),
                      icon: const Icon(Icons.add_rounded, size: 17),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final sz in ExcelFormattingOptions.fontSizePresets)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('$sz'),
                        selected: draft.dataFontSize == sz,
                        onSelected: busy
                            ? null
                            : (_) => setS(
                                  () => draft = draft.copyWith(
                                    dataFontSize: sz,
                                    headerFontSize: sz,
                                  ),
                                ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      for (final isWhiteOpt in const [false, true]) ...[
                        if (isWhiteOpt) const SizedBox(width: 4),
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: busy
                                ? null
                                : () => setS(() {
                                      draft = isWhiteOpt
                                          ? ExcelFormattingOptions.normalWhite(
                                              fontFamily: draft.fontFamily,
                                              headerFontSize:
                                                  draft.headerFontSize,
                                              dataFontSize: draft.dataFontSize,
                                            )
                                          : draft.copyWith(
                                              plainWhite: false,
                                              headerBgHex:
                                                  draft.headerBgHex == '#FFFFFF'
                                                      ? '#1D4ED8'
                                                      : draft.headerBgHex,
                                              headerTextHex:
                                                  draft.headerBgHex == '#FFFFFF'
                                                      ? '#FFFFFF'
                                                      : draft.headerTextHex,
                                            );
                                    }),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: draft.plainWhite == isWhiteOpt
                                    ? scheme.primaryContainer
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Center(
                                child: Text(
                                  isWhiteOpt
                                      ? 'Normal White'
                                      : 'Colored Header',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: draft.plainWhite == isWhiteOpt
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: draft.plainWhite == isWhiteOpt
                                        ? scheme.onPrimaryContainer
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Share Access & Restrictions',
                  style: Theme.of(ctx).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in SheetAccessMode.values)
                      ChoiceChip(
                        avatar: Icon(
                          switch (m) {
                            SheetAccessMode.edit => Icons.edit_outlined,
                            SheetAccessMode.viewOnly =>
                              Icons.visibility_outlined,
                            SheetAccessMode.restricted =>
                              Icons.lock_outline_rounded,
                          },
                          size: 15,
                        ),
                        label: Text(m.label),
                        selected: accessMode == m,
                        onSelected: (busy || linkBusy || !canManage)
                            ? null
                            : (_) => setS(() {
                                  accessMode = m;
                                  linkStatusBanner = null;
                                }),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  canManage
                      ? modeHint
                      : 'Only Owner (${initPolicy?.ownerName ?? 'Owner'}) can change sheet access.',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: canManage
                            ? scheme.onSurfaceVariant
                            : AppTheme.danger,
                      ),
                ),
                if (accessMode == SheetAccessMode.restricted) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: editorsCtrl,
                    enabled: canManage && !busy && !linkBusy,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Allowed Editor Emails',
                      hintText: 'teammate@gmail.com, lead@gmail.com',
                      prefixIcon: Icon(Icons.group_add_outlined, size: 18),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.link_rounded,
                            size: 18,
                            color: (isNowLinked || copiedLinkUrl != null)
                                ? AppTheme.accent
                                : AppTheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              copiedLinkUrl != null
                                  ? 'Working Link Ready (${accessMode.label})'
                                  : 'Create & Send New Link (${accessMode.label})',
                              style: Theme.of(ctx)
                                  .textTheme
                                  .labelMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Creates a fresh Google Sheet cloud link (or instant offline Smart Excel link) with ${accessMode.label} permission.',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                      if (linkStatusBanner != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          linkStatusBanner!,
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                      if (copiedLinkUrl != null &&
                          copiedLinkUrl!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: scheme.outlineVariant,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  copiedLinkUrl!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(ctx).textTheme.bodySmall,
                                ),
                              ),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 28,
                                  height: 28,
                                ),
                                tooltip: 'Copy link',
                                onPressed: () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: copiedLinkUrl!),
                                  );
                                  if (ctx.mounted) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      const SnackBar(
                                        content: Text('Link copied!'),
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.copy_rounded, size: 15),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: (busy || linkBusy)
                                  ? null
                                  : () async {
                                      setS(() {
                                        linkBusy = true;
                                        linkStatusBanner = null;
                                      });
                                      final notifier = ref
                                          .read(workspaceProvider.notifier);
                                      final emails =
                                          _parseShareEmails(editorsCtrl.text);
                                      try {
                                        final res = await notifier
                                            .shareGoogleSheetWithAccess(
                                          mode: accessMode,
                                          allowedEditorEmails: emails,
                                          convertIfLocal: true,
                                          forceNewLink: true,
                                          promptGoogleAuthIfNeeded: true,
                                        );
                                        await Clipboard.setData(
                                          ClipboardData(text: res.shareUrl),
                                        );
                                        if (!ctx.mounted) return;
                                        setS(() {
                                          copiedLinkUrl = res.shareUrl;
                                          includeGoogleLink = true;
                                          linkStatusBanner =
                                              'New Google link created & copied!';
                                        });
                                      } catch (_) {
                                        // Guaranteed working Smart Excel link fallback when Google/network is unavailable.
                                        try {
                                          final smartUrl = await notifier
                                              .createSmartSheetShareLink(
                                            preview: preview,
                                            mode: accessMode,
                                            allowedEditorEmails: emails,
                                          );
                                          await Clipboard.setData(
                                            ClipboardData(text: smartUrl),
                                          );
                                          if (!ctx.mounted) return;
                                          setS(() {
                                            copiedLinkUrl = smartUrl;
                                            includeGoogleLink = true;
                                            linkStatusBanner =
                                                'New Smart Excel Link (${accessMode.label}) created & copied! Works in-app & offline.';
                                          });
                                        } catch (e2) {
                                          if (!ctx.mounted) return;
                                          ScaffoldMessenger.of(ctx)
                                              .showSnackBar(
                                            SnackBar(
                                              backgroundColor: AppTheme.danger,
                                              content: Text('$e2'),
                                            ),
                                          );
                                        }
                                      } finally {
                                        if (ctx.mounted) {
                                          setS(() => linkBusy = false);
                                        }
                                      }
                                    },
                              icon: linkBusy
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.add_link_rounded, size: 17),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  linkBusy
                                      ? 'Creating Link...'
                                      : (copiedLinkUrl != null
                                          ? 'Create New Link'
                                          : 'Create Sheet Link & Copy'),
                                  maxLines: 1,
                                ),
                              ),
                            ),
                          ),
                          if (copiedLinkUrl != null &&
                              copiedLinkUrl!.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: (busy || linkBusy)
                                  ? null
                                  : () async {
                                      await SharePlus.instance.share(
                                        ShareParams(
                                          subject: preview.fileName,
                                          text:
                                              '${preview.fileName} (${accessMode.label})\nOpen in Smart Excel / Sheets:\n$copiedLinkUrl',
                                        ),
                                      );
                                    },
                              icon: const Icon(Icons.send_rounded, size: 16),
                              label: const Text('Send Link'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: (busy || linkBusy)
                        ? null
                        : () async {
                            setS(() => busy = true);
                            try {
                              if (canManage &&
                                  ref.read(workspaceProvider).activeSheetPolicy !=
                                      null) {
                                await ref
                                    .read(workspaceProvider.notifier)
                                    .updateActiveSheetAccessMode(
                                      mode: accessMode,
                                      allowedEditorEmails: _parseShareEmails(
                                        editorsCtrl.text,
                                      ),
                                      syncRemotePermissions: true,
                                    );
                              }
                              final updated = await ref
                                  .read(workspaceProvider.notifier)
                                  .updateExcelFormatting(
                                    draft,
                                    applyToActiveWorkbook: true,
                                  );
                              final target = updated ?? preview;
                              if (ctx.mounted) {
                                await dispatchExcelXlsxShare(
                                  context: ctx,
                                  ref: ref,
                                  preview: target,
                                  formatting: draft,
                                  accessMode: accessMode,
                                  extraShareLink:
                                      includeGoogleLink ? copiedLinkUrl : null,
                                );
                              }
                              if (ctx.mounted) {
                                Navigator.pop(ctx, target);
                              }
                            } catch (e) {
                              setS(() => busy = false);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.danger,
                                    content: Text('Share failed: $e'),
                                  ),
                                );
                              }
                            }
                          },
                    icon: busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.share_rounded),
                    label: Text(busy ? 'Preparing .xlsx...' : 'Share .xlsx Now'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  ).whenComplete(editorsCtrl.dispose);
}

// -----------------------------------------------------------------------------
// #7 Voice-to-Row ("Speak & Add to Excel") Sheet
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showVoiceToRowSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview preview,
) {
  final autoSvc = ref.read(excelAutomationServiceProvider);
  final voiceSvc = ref.read(voiceEntryServiceProvider);
  final speechCtrl = TextEditingController();
  var listening = false;
  var busy = false;
  String? statusHint;

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final mapped = autoSvc.parseSpokenRowToColumns(
          spokenText: speechCtrl.text,
          headers: preview.headers,
        );

        Future<void> toggleMic() async {
          if (listening) {
            await voiceSvc.stop();
            setS(() {
              listening = false;
              statusHint = 'Paused. Review mapped columns below.';
            });
            return;
          }
          setS(() {
            listening = true;
            statusHint = 'Initializing microphone...';
          });
          final ok = await voiceSvc.initialize(
            onStatus: (s) {
              if (s == 'done' || s == 'notListening') {
                if (ctx.mounted) setS(() => listening = false);
              }
            },
          );
          if (!ok) {
            if (ctx.mounted) {
              setS(() {
                listening = false;
                statusHint =
                    'Mic unavailable on this device — type comma-separated values below (e.g. "Soap, 5, 180").';
              });
            }
            return;
          }
          setS(() => statusHint = 'Listening... Speak values separated by pauses or "and"');
          await voiceSvc.startListening(
            onResult: (words, isFinal) {
              if (!ctx.mounted) return;
              speechCtrl.text = words;
              setS(() {
                if (isFinal) {
                  listening = false;
                  statusHint = 'Captured! Check preview & tap Save.';
                }
              });
            },
          );
        }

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
              Row(
                children: [
                  const Icon(Icons.mic_rounded, color: AppTheme.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Voice-to-Row Entry',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: busy
                        ? null
                        : () async {
                            await voiceSvc.stop();
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Text(
                'Speak naturally (e.g. "Name Ravi, Amount 500, Paid") or say values in column order.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Center(
                child: FilledButton.tonalIcon(
                  onPressed: busy ? null : toggleMic,
                  icon: Icon(listening ? Icons.stop_rounded : Icons.mic_rounded),
                  label: Text(listening ? 'Stop Listening' : 'Tap to Speak'),
                ),
              ),
              if (statusHint != null) ...[
                const SizedBox(height: 8),
                Text(
                  statusHint!,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: AppTheme.primary,
                      ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: speechCtrl,
                maxLines: 2,
                onChanged: (_) => setS(() {}),
                decoration: const InputDecoration(
                  labelText: 'Spoken / Quick Row Text',
                  hintText: 'e.g. Name Ravi, Amount 1250, Paid',
                ),
              ),
              if (mapped.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Mapped Cells Preview:',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: mapped.entries.map((e) {
                    final colIdx = ExcelService.columnLetterToIndex(e.key);
                    final h = colIdx < preview.headers.length
                        ? preview.headers[colIdx].trim()
                        : e.key;
                    return StatusPill(
                      label: '${e.key} ($h): ${e.value}',
                      color: AppTheme.accent,
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: busy || mapped.isEmpty
                      ? null
                      : () async {
                          setS(() => busy = true);
                          try {
                            await voiceSvc.stop();
                            final updated = await ref
                                .read(workspaceProvider.notifier)
                                .addManualWorkbookRow(
                                  columnValues: mapped,
                                  sheetName: preview.activeSheet,
                                );
                            if (ref.read(appSettingsProvider).autoVoiceConfirm) {
                              await ref
                                  .read(ttsVoiceServiceProvider)
                                  .speakConfirmation(
                                    label: mapped.values.first,
                                    value: mapped.values.last,
                                    languageCode: ref
                                        .read(localeProvider)
                                        .languageCode,
                                  );
                            }
                            if (ctx.mounted) Navigator.pop(ctx, updated);
                          } catch (e) {
                            setS(() => busy = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  backgroundColor: AppTheme.danger,
                                  content: Text('$e'),
                                ),
                              );
                            }
                          }
                        },
                  icon: const Icon(Icons.playlist_add_check_rounded),
                  label: Text(busy ? 'Saving Row...' : 'Save Row to Excel'),
                ),
              ),
            ],
          ),
        );
      },
    ),
  ).whenComplete(() {
    voiceSvc.stop();
    speechCtrl.dispose();
  });
}

// -----------------------------------------------------------------------------
// #10 Filtered Export & WhatsApp Summary Sheet
// -----------------------------------------------------------------------------

Future<void> showExportFilteredSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview preview,
  List<List<String>> rowsToExport,
) async {
  final autoSvc = ref.read(excelAutomationServiceProvider);
  final isSubset = rowsToExport.length != preview.sampleRows.length;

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
            isSubset
                ? 'Export Filtered Rows (${rowsToExport.length})'
                : 'Export & Share (${rowsToExport.length} rows)',
            style: Theme.of(ctx).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.chat_outlined, color: AppTheme.accent),
            title: const Text('Share WhatsApp / Text Summary'),
            subtitle: const Text('Formatted totals + top rows ready to paste'),
            onTap: () async {
              final text = autoSvc.buildWhatsAppTextSummary(
                preview,
                overrideRows: rowsToExport,
              );
              Navigator.pop(ctx);
              await SharePlus.instance.share(ShareParams(text: text));
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.table_view_rounded, color: AppTheme.primary),
            title: Text(isSubset ? 'Share Filtered .xlsx' : 'Share .xlsx Workbook'),
            onTap: () async {
              Navigator.pop(ctx);
              try {
                final targetPath = isSubset
                    ? await autoSvc.exportFilteredRowsWorkbook(
                        preview: preview,
                        rows: rowsToExport,
                      )
                    : preview.filePath;
                final sharePath =
                    await ref.read(excelServiceProvider).prepareFreshShareCopy(
                          filePath: targetPath,
                          sheetName: preview.activeSheet,
                          formatting:
                              ref.read(appSettingsProvider).excelFormatting,
                        );
                final fileName = p.basename(sharePath);
                await SharePlus.instance.share(
                  ShareParams(
                    files: [
                      XFile(
                        sharePath,
                        mimeType: _xlsxMimeType,
                        name: fileName,
                      ),
                    ],
                    subject: fileName,
                    text: '$fileName (${preview.activeSheet})',
                  ),
                );
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: AppTheme.danger,
                      content: Text('Could not share .xlsx: $e'),
                    ),
                  );
                }
              }
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('Export Clean A4 PDF'),
            onTap: () async {
              Navigator.pop(ctx);
              final pdfSvc = ref.read(pdfReportServiceProvider);
              final bytes = await pdfSvc.buildSheetPdf(
                title: ExcelService.cleanDisplayTitle(preview.fileName),
                sheetName: preview.activeSheet,
                headers: preview.headers,
                rows: rowsToExport,
                accountEmail: ref.read(workspaceProvider).googleAccount?.email,
              );
              await pdfSvc.shareOrPrintPdf(
                bytes: bytes,
                fileName: '${ExcelService.cleanDisplayTitle(preview.fileName)}.pdf',
              );
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.download_outlined),
            title: const Text('Export RFC-4180 CSV'),
            onTap: () async {
              Navigator.pop(ctx);
              final dir = await getApplicationDocumentsDirectory();
              final csvDir = Directory(p.join(dir.path, 'exports'));
              if (!await csvDir.exists()) await csvDir.create(recursive: true);
              final csvPath = p.join(
                csvDir.path,
                '${ExcelService.cleanDisplayTitle(preview.fileName)}_${DateTime.now().millisecondsSinceEpoch}.csv',
              );
              final csvData = const ListToCsvConverter().convert([
                preview.headers,
                ...rowsToExport,
              ]);
              await File(csvPath).writeAsString(csvData, flush: true);
              await SharePlus.instance.share(
                ShareParams(files: [XFile(csvPath)]),
              );
            },
          ),
        ],
      ),
    ),
  );
}

// -----------------------------------------------------------------------------
// #4 Compare & Lookup (VLOOKUP) Two Sheets
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showCompareTwoSheetsSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview? activePreview,
) async {
  if (activePreview == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Load a primary Excel workbook first.')),
    );
    return null;
  }

  final autoSvc = ref.read(excelAutomationServiceProvider);
  final excelSvc = ref.read(excelServiceProvider);
  ExcelWorkbookPreview? secPreview;
  var pKeyCol = ExcelService.columnLetterToIndex(activePreview.keyColumnLetter);
  var sKeyCol = 0;
  var sValCol = 0;
  SheetComparisonResult? diff;
  var busy = false;

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final pColCount = _effectiveColCount(activePreview);
        final sColCount = secPreview == null ? 0 : _effectiveColCount(secPreview!);

        Future<void> pickSecondary() async {
          setS(() => busy = true);
          try {
            final res = await FilePicker.pickFile(type: FileType.any);
            if (res == null) {
              setS(() => busy = false);
              return;
            }
            final bytes = await res.readAsBytes().catchError((_) => Uint8List(0));
            final saved = await excelSvc.persistUploadedWorkbook(
              sourcePath: res.path,
              bytes: bytes.isNotEmpty ? bytes : null,
              originalFileName: res.name,
            );
            final loaded = await excelSvc.inspectWorkbook(saved);
            setS(() {
              secPreview = loaded;
              sKeyCol = ExcelService.columnLetterToIndex(loaded.keyColumnLetter);
              sValCol = _effectiveColCount(loaded) > 1 ? 1 : 0;
              diff = null;
              busy = false;
            });
          } catch (e) {
            setS(() => busy = false);
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
              );
            }
          }
        }

        return ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.86),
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
                    const Icon(Icons.compare_arrows_rounded, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Compare & VLOOKUP Sheets',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: busy ? null : () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                Text(
                  'Primary: ${activePreview.fileName} (${activePreview.totalDataRows} rows)',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                if (pColCount > 0)
                  DropdownButtonFormField<int>(
                    initialValue: pKeyCol,
                    decoration:
                        const InputDecoration(labelText: 'Primary Match Key Column'),
                    items: List.generate(
                      pColCount,
                      (i) => DropdownMenuItem(
                        value: i,
                        child: Text(_colLabel(activePreview, i)),
                      ),
                    ),
                    onChanged:
                        busy ? null : (v) => setS(() => pKeyCol = v ?? 0),
                  ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: busy ? null : pickSecondary,
                    icon: const Icon(Icons.upload_file_rounded),
                    label: Text(
                      secPreview == null
                          ? 'Pick Second Sheet (.xlsx / .csv)'
                          : 'Second: ${secPreview!.fileName}',
                    ),
                  ),
                ),
                if (secPreview != null && sColCount > 0) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: sKeyCol,
                          isExpanded: true,
                          decoration:
                              const InputDecoration(labelText: 'Sheet 2 Key'),
                          items: List.generate(
                            sColCount,
                            (i) => DropdownMenuItem(
                              value: i,
                              child: Text(
                                _colLabel(secPreview!, i),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          onChanged:
                              busy ? null : (v) => setS(() => sKeyCol = v ?? 0),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: sValCol,
                          isExpanded: true,
                          decoration:
                              const InputDecoration(labelText: 'Copy Value Col'),
                          items: List.generate(
                            sColCount,
                            (i) => DropdownMenuItem(
                              value: i,
                              child: Text(
                                _colLabel(secPreview!, i),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          onChanged:
                              busy ? null : (v) => setS(() => sValCol = v ?? 0),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () async {
                                  setS(() => busy = true);
                                  try {
                                    final res = await autoSvc.compareWorkbooks(
                                      primaryPath: activePreview.filePath,
                                      primarySheet: activePreview.activeSheet,
                                      primaryKeyCol: pKeyCol,
                                      secondaryPath: secPreview!.filePath,
                                      secondarySheet: secPreview!.activeSheet,
                                      secondaryKeyCol: sKeyCol,
                                    );
                                    if (ctx.mounted) {
                                      setS(() => diff = res);
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(
                                          backgroundColor: AppTheme.danger,
                                          content: Text('Compare failed: $e'),
                                        ),
                                      );
                                    }
                                  } finally {
                                    if (ctx.mounted) setS(() => busy = false);
                                  }
                                },
                          icon: const Icon(Icons.difference_outlined, size: 18),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Compare', maxLines: 1, softWrap: false),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: busy
                              ? null
                              : () async {
                                  setS(() => busy = true);
                                  try {
                                    final res = await ref
                                        .read(workspaceProvider.notifier)
                                        .applyVlookupFillFromSecondary(
                                          secondaryPath: secPreview!.filePath,
                                          secondarySheet: secPreview!.activeSheet,
                                          primaryKeyCol: pKeyCol,
                                          secondaryKeyCol: sKeyCol,
                                          secondarySourceCol: sValCol,
                                        );
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(
                                          backgroundColor: AppTheme.accent,
                                          content: Text(
                                            'VLOOKUP filled ${res.updatedRows} matching rows!',
                                          ),
                                        ),
                                      );
                                      Navigator.pop(ctx, res.preview);
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setS(() => busy = false);
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(
                                          backgroundColor: AppTheme.danger,
                                          content: Text('VLOOKUP failed: $e'),
                                        ),
                                      );
                                    }
                                  }
                                },
                          icon: const Icon(Icons.merge_type_rounded),
                          label: const Text('VLOOKUP Fill'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (diff != null) ...[
                  const SizedBox(height: 12),
                  SmartCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Comparison Result',
                          style: Theme.of(ctx).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            StatusPill(
                              label: 'Matched: ${diff!.matchedCount}',
                              color: AppTheme.accent,
                            ),
                            StatusPill(
                              label: 'Only in Primary: ${diff!.onlyInPrimary.length}',
                              color: AppTheme.warning,
                            ),
                            StatusPill(
                              label:
                                  'Only in Sheet 2: ${diff!.onlyInSecondary.length}',
                              color: AppTheme.primary,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

// -----------------------------------------------------------------------------
// #8 Multi-File Merge & Split Sheet Tools
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showMergeOrSplitWorkbooksSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview? activePreview, {
  List<String>? initialSourcePaths,
}) {
  final excelSvc = ref.read(excelServiceProvider);
  final pickedPaths = <String>[
    if (initialSourcePaths != null)
      ...initialSourcePaths
    else if (activePreview != null)
      activePreview.filePath,
  ];
  final titleCtrl = TextEditingController(text: 'Combined_Master_Sheet');
  var includeSource = true;
  var tab = 0;
  var splitCol = 0;
  var busy = false;

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final colCount = activePreview == null ? 0 : _effectiveColCount(activePreview);
        final savedSessions = ref.read(workspaceProvider).sessions;
        final savedChoices = savedSessions
            .where((s) => !pickedPaths.contains(s.excelFilePath))
            .toList();

        Future<void> addMoreFiles() async {
          final res = await FilePicker.pickFiles(
            type: FileType.any,
          );
          if (res.isEmpty) return;
          setS(() => busy = true);
          final userFolderId = ref.read(authProvider).user?.id;
          try {
            for (final f in res) {
              final bytes =
                  await f.readAsBytes().catchError((_) => Uint8List(0));
              final saved = await excelSvc.persistUploadedWorkbook(
                sourcePath: f.path,
                bytes: bytes.isNotEmpty ? bytes : null,
                originalFileName: f.name,
                userFolderId: userFolderId,
              );
              if (!pickedPaths.contains(saved)) pickedPaths.add(saved);
            }
          } finally {
            if (ctx.mounted) setS(() => busy = false);
          }
        }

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
              Row(
                children: [
                  const Icon(Icons.call_merge_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Merge & Split Workbooks',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Merge Files')),
                    ButtonSegment(value: 1, label: Text('Split Active')),
                  ],
                  selected: {tab},
                  onSelectionChanged:
                      busy ? null : (v) => setS(() => tab = v.first),
                ),
              ),
              const SizedBox(height: 12),
              if (tab == 0) ...[
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Merged Master Workbook Title',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Add "Source File" column'),
                  value: includeSource,
                  onChanged: busy ? null : (v) => setS(() => includeSource = v),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final path in pickedPaths)
                      Chip(
                        label: Text(p.basename(path)),
                        onDeleted: busy
                            ? null
                            : () => setS(() => pickedPaths.remove(path)),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add .xlsx / .csv'),
                      onPressed: busy ? null : addMoreFiles,
                    ),
                    for (final s in savedChoices.take(6))
                      ActionChip(
                        avatar: const Icon(Icons.playlist_add_rounded, size: 18),
                        label: Text(s.title),
                        onPressed: busy
                            ? null
                            : () => setS(() {
                                  if (!pickedPaths.contains(s.excelFilePath)) {
                                    pickedPaths.add(s.excelFilePath);
                                  }
                                }),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy || pickedPaths.length < 2
                        ? null
                        : () async {
                            setS(() => busy = true);
                            try {
                              final res = await ref
                                  .read(workspaceProvider.notifier)
                                  .mergeWorkbooksAndActivate(
                                    sourceFilePaths: pickedPaths,
                                    outputTitle: titleCtrl.text,
                                    includeSourceColumn: includeSource,
                                  );
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.accent,
                                    content: Text(
                                      'Merged ${pickedPaths.length} files (${res.totalMergedRows} rows)!',
                                    ),
                                  ),
                                );
                                Navigator.pop(ctx, res.preview);
                              }
                            } catch (e) {
                              setS(() => busy = false);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.danger,
                                    content: Text('$e'),
                                  ),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.merge_rounded),
                    label: Text(
                      busy
                          ? 'Merging...'
                          : 'Merge ${pickedPaths.length} Files Into Master',
                    ),
                  ),
                ),
              ] else ...[
                if (activePreview == null || colCount == 0)
                  const Text('Open a workbook with data rows first to split into tabs.')
                else ...[
                  DropdownButtonFormField<int>(
                    initialValue: splitCol,
                    decoration: const InputDecoration(
                      labelText: 'Split Rows Into Tabs By Column',
                    ),
                    items: List.generate(
                      colCount,
                      (i) => DropdownMenuItem(
                        value: i,
                        child: Text(_colLabel(activePreview, i)),
                      ),
                    ),
                    onChanged:
                        busy ? null : (v) => setS(() => splitCol = v ?? 0),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              setS(() => busy = true);
                              try {
                                final res = await ref
                                    .read(workspaceProvider.notifier)
                                    .splitActiveSheetByColumn(splitCol);
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      backgroundColor: AppTheme.accent,
                                      content: Text(
                                        'Created ${res.createdTabs.length} category tabs!',
                                      ),
                                    ),
                                  );
                                  Navigator.pop(ctx, res.preview);
                                }
                              } catch (e) {
                                setS(() => busy = false);
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      backgroundColor: AppTheme.danger,
                                      content: Text('$e'),
                                    ),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.call_split_rounded),
                      label: Text(busy ? 'Splitting...' : 'Split Into Worksheet Tabs'),
                    ),
                  ),
                ],
              ],
            ],
          ),
        );
      },
    ),
  ).whenComplete(titleCtrl.dispose);
}

// -----------------------------------------------------------------------------
// Paste WhatsApp / SMS / Clipboard Text -> Structured Excel Rows
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showPasteTextToExcelSheet(
  BuildContext context,
  WidgetRef ref,
  ExcelWorkbookPreview preview,
) {
  final autoSvc = ref.read(excelAutomationServiceProvider);
  final textCtrl = TextEditingController();
  var busy = false;

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final parsedRows = autoSvc.parseTextBlockToRows(textCtrl.text);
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
              Row(
                children: [
                  const Icon(Icons.content_paste_go_rounded, color: AppTheme.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Paste Text → Excel Rows',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Text(
                'Paste WhatsApp, SMS, CSV, or tabular text. Each line auto-splits into Excel columns.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: busy
                      ? null
                      : () async {
                          final clip = await Clipboard.getData('text/plain');
                          if (clip?.text != null && clip!.text!.isNotEmpty) {
                            textCtrl.text = clip.text!;
                            setS(() {});
                          }
                        },
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: const Text('Paste from Clipboard'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: textCtrl,
                maxLines: 5,
                onChanged: (_) => setS(() {}),
                decoration: const InputDecoration(
                  labelText: 'Multi-line Text / Notes / List',
                  hintText: 'Milk - 64\nBread - 45\nCoffee, 2, 180',
                ),
              ),
              if (parsedRows.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Detected ${parsedRows.length} rows preview:',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                for (final r in parsedRows.take(5))
                  Text(
                    '• ${r.join(' | ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: busy || parsedRows.isEmpty
                      ? null
                      : () async {
                          setS(() => busy = true);
                          try {
                            final res = await ref
                                .read(workspaceProvider.notifier)
                                .appendBatchRowsToActiveSheet(parsedRows);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  backgroundColor: AppTheme.accent,
                                  content: Text(
                                    'Added ${res.addedCount} rows into ${preview.activeSheet}!',
                                  ),
                                ),
                              );
                              Navigator.pop(ctx, res.preview);
                            }
                          } catch (e) {
                            setS(() => busy = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  backgroundColor: AppTheme.danger,
                                  content: Text('$e'),
                                ),
                              );
                            }
                          }
                        },
                  icon: const Icon(Icons.playlist_add_check_rounded),
                  label: Text(
                    busy
                        ? 'Importing...'
                        : 'Add ${parsedRows.length} Rows to Excel',
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  ).whenComplete(textCtrl.dispose);
}

// -----------------------------------------------------------------------------
// Shared Template-Powered New Sheet Creator (used by Home & Setup screens)
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showCreateNewSheetBottomSheet(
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
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: () async {
                  Navigator.pop(ctx, false);
                  await pickAndUploadExcelWorkbook(
                    context,
                    ref,
                    activateOnCurrentSession: true,
                    openEditorOnSuccess: true,
                  );
                },
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text(
                  'Convert File -> New Excel (PDF, PPT, TXT, Image)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Quick Real-Life Templates',
              style: Theme.of(ctx).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: ExcelTemplatePreset.presets
                  .map(
                    (preset) => ActionChip(
                      label: Text(preset.label),
                      onPressed: () {
                        titleCtrl.text = preset.defaultFileName;
                        tabCtrl.text = preset.defaultTabName;
                        headersCtrl.text = preset.headers.join(', ');
                      },
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            Consumer(
              builder: (_, sRef, __) {
                final fmt = sRef.watch(
                  appSettingsProvider.select((s) => s.excelFormatting),
                );
                final colorLabel = fmt.plainWhite
                    ? 'Normal White'
                    : ExcelHeaderColorPreset.presets
                        .firstWhere(
                          (p) =>
                              p.bgHex.toUpperCase() ==
                              fmt.headerBgHex.toUpperCase(),
                          orElse: () => const ExcelHeaderColorPreset(
                            name: 'Custom',
                            bgHex: '#1D4ED8',
                            textHex: '#FFFFFF',
                          ),
                        )
                        .name;
                return SmartCard(
                  onTap: () => showExcelFormattingSheet(ctx, sRef),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: _parseHexColor(
                            fmt.plainWhite ? '#FFFFFF' : fmt.headerBgHex,
                            AppTheme.primary,
                          ),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: Theme.of(ctx).colorScheme.outlineVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Format: ${fmt.fontFamily} • $colorLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                      const Text(
                        'Change',
                        style: TextStyle(
                          color: AppTheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                );
              },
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

  try {
    if (confirmed != true) return null;
    final headers = headersCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return await ref.read(workspaceProvider.notifier).createNewSheetWorkbook(
          title: titleCtrl.text.trim(),
          sheetName: tabCtrl.text.trim(),
          headers: headers,
        );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not create sheet: $e'),
        ),
      );
    }
    return null;
  } finally {
    titleCtrl.dispose();
    tabCtrl.dispose();
    headersCtrl.dispose();
  }
}

Color parseExcelHexColor(String hex, Color fallback) {
  final clean = hex.replaceFirst('#', '').trim();
  if (clean.length == 6) {
    final val = int.tryParse('FF$clean', radix: 16);
    if (val != null) return Color(val);
  }
  return fallback;
}

Color _parseHexColor(String hex, Color fallback) =>
    parseExcelHexColor(hex, fallback);

// -----------------------------------------------------------------------------
// Excel Font & Header Color / Normal White Formatting Picker Sheet
// -----------------------------------------------------------------------------

Future<ExcelWorkbookPreview?> showExcelFormattingSheet(
  BuildContext context,
  WidgetRef ref, {
  ExcelWorkbookPreview? preview,
}) {
  var draft = ref.read(appSettingsProvider).excelFormatting;
  var busy = false;
  final color1HexCtrl = TextEditingController(text: draft.headerBgHex);
  final color2HexCtrl = TextEditingController(text: draft.stripeBgHex);
  final borderHexCtrl = TextEditingController(text: draft.borderColorHex);
  var activeColorSlot = 0; // 0 = Color 1 (Header), 1 = Color 2 (Row/Stripe), 2 = Border Color

  const customPaletteSwatches = <String>[
    '#1D4ED8',
    '#0F766E',
    '#059669',
    '#4338CA',
    '#7C3AED',
    '#BE185D',
    '#DC2626',
    '#D97706',
    '#1E293B',
    '#0F172A',
    '#DBEAFE',
    '#CCFBF1',
    '#DCFCE7',
    '#FEF3C7',
    '#FCE7F3',
    '#F1F5F9',
  ];

  const borderSwatches = <({String label, String hex})>[
    (label: 'Slate', hex: '#94A3B8'),
    (label: 'Dark', hex: '#334155'),
    (label: 'Black', hex: '#0F172A'),
    (label: 'Blue', hex: '#3B82F6'),
    (label: 'Green', hex: '#10B981'),
  ];

  void syncControllersFromDraft() {
    color1HexCtrl.text = draft.headerBgHex;
    color2HexCtrl.text = draft.stripeBgHex;
    borderHexCtrl.text = draft.borderColorHex;
  }

  return showMobileBottomSheet<ExcelWorkbookPreview?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final scheme = Theme.of(ctx).colorScheme;
        final previewHeaderBg = draft.plainWhite
            ? Colors.white
            : _parseHexColor(draft.headerBgHex, AppTheme.primary);
        final previewHeaderFg = draft.plainWhite
            ? const Color(0xFF0F172A)
            : _parseHexColor(draft.headerTextHex, Colors.white);
        final previewOddRowBg =
            (draft.plainWhite || !draft.zebraStripes)
                ? Colors.white
                : _parseHexColor(draft.stripeBgHex, const Color(0xFFF8FAFC));
        final previewBorderColor =
            _parseHexColor(draft.borderColorHex, const Color(0xFF94A3B8));
        final isSerif = draft.fontFamily.toLowerCase().contains('times') ||
            draft.fontFamily.toLowerCase().contains('georgia') ||
            draft.fontFamily.toLowerCase().contains('cambria');

        final previewOuterBorder = switch (draft.borderMode) {
          ExcelBorderMode.allBorders =>
            Border.all(color: previewBorderColor, width: 1.0),
          ExcelBorderMode.thickAllBorders =>
            Border.all(color: previewBorderColor, width: 1.8),
          ExcelBorderMode.outerAndHeader =>
            Border.all(color: previewBorderColor, width: 1.6),
          ExcelBorderMode.headerOnly =>
            Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
          ExcelBorderMode.none =>
            Border.all(color: scheme.outlineVariant.withValues(alpha: 0.3)),
        };

        final activeHexCtrl = switch (activeColorSlot) {
          0 => color1HexCtrl,
          1 => color2HexCtrl,
          _ => borderHexCtrl,
        };

        void applySelectedHex(String rawHex) {
          final norm = ExcelFormattingOptions.normalizeHexColor(rawHex);
          if (norm == null) return;
          setS(() {
            if (activeColorSlot == 0) {
              draft = draft.copyWith(
                plainWhite: false,
                headerBgHex: norm,
                headerTextHex:
                    ExcelFormattingOptions.contrastTextHexFor(norm),
              );
            } else if (activeColorSlot == 1) {
              draft = draft.copyWith(
                plainWhite: false,
                zebraStripes: true,
                stripeBgHex: norm,
              );
            } else {
              draft = draft.copyWith(
                borderColorHex: norm,
                borderMode: draft.borderMode == ExcelBorderMode.none
                    ? ExcelBorderMode.allBorders
                    : draft.borderMode,
              );
            }
            syncControllersFromDraft();
          });
        }

        return ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.88),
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
                    const Icon(Icons.palette_outlined, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Excel Format & Header Style',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: busy ? null : () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // Live Mini Preview Table (reflects Borders + Color 1 + Color 2 + Font)
                Container(
                  decoration: BoxDecoration(
                    border: previewOuterBorder,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Table(
                    border: switch (draft.borderMode) {
                      ExcelBorderMode.allBorders => TableBorder(
                          horizontalInside: BorderSide(
                            color: previewBorderColor,
                            width: 0.9,
                          ),
                          verticalInside: BorderSide(
                            color: previewBorderColor,
                            width: 0.9,
                          ),
                        ),
                      ExcelBorderMode.thickAllBorders => TableBorder(
                          horizontalInside: BorderSide(
                            color: previewBorderColor,
                            width: 1.6,
                          ),
                          verticalInside: BorderSide(
                            color: previewBorderColor,
                            width: 1.6,
                          ),
                        ),
                      ExcelBorderMode.outerAndHeader ||
                      ExcelBorderMode.headerOnly =>
                        const TableBorder(
                          horizontalInside: BorderSide(
                            color: Colors.transparent,
                            width: 0,
                          ),
                        ),
                      ExcelBorderMode.none => const TableBorder(),
                    },
                    children: [
                      TableRow(
                        decoration: BoxDecoration(
                          color: previewHeaderBg,
                          border: draft.borderMode == ExcelBorderMode.headerOnly ||
                                  draft.borderMode ==
                                      ExcelBorderMode.outerAndHeader ||
                                  draft.borderMode == ExcelBorderMode.allBorders ||
                                  draft.borderMode ==
                                      ExcelBorderMode.thickAllBorders
                              ? Border(
                                  bottom: BorderSide(
                                    color: previewBorderColor,
                                    width: 1.6,
                                  ),
                                )
                              : null,
                        ),
                        children: [
                          for (final h in const ['ID', 'Item', 'Amount'])
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Text(
                                h,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: isSerif ? 'serif' : null,
                                  fontWeight: FontWeight.w700,
                                  fontSize: draft.headerFontSize + 1.0,
                                  color: previewHeaderFg,
                                ),
                              ),
                            ),
                        ],
                      ),
                      for (var r = 0; r < 2; r++)
                        TableRow(
                          decoration: BoxDecoration(
                            color: r.isOdd ? previewOddRowBg : Colors.white,
                          ),
                          children: [
                            for (final cell in (r == 0
                                ? const ['001', 'Notebook', '120']
                                : const ['002', 'Pen Box', '85']))
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                child: Text(
                                  cell,
                                  style: TextStyle(
                                    fontFamily: isSerif ? 'serif' : null,
                                    fontSize: draft.dataFontSize + 1.0,
                                    color: const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Table Borders (All Borders & Grid)',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final bMode in ExcelBorderMode.values)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          switch (bMode) {
                            ExcelBorderMode.allBorders =>
                              Icons.border_all_rounded,
                            ExcelBorderMode.thickAllBorders =>
                              Icons.grid_on_rounded,
                            ExcelBorderMode.outerAndHeader =>
                              Icons.border_outer_rounded,
                            ExcelBorderMode.headerOnly =>
                              Icons.border_bottom_rounded,
                            ExcelBorderMode.none => Icons.border_clear_rounded,
                          },
                          size: 16,
                        ),
                        label: Text(bMode.label),
                        selected: draft.borderMode == bMode,
                        onSelected: busy
                            ? null
                            : (_) => setS(
                                  () => draft = draft.copyWith(borderMode: bMode),
                                ),
                      ),
                  ],
                ),
                if (draft.borderMode != ExcelBorderMode.none) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Border:',
                        style: Theme.of(ctx).textTheme.labelMedium,
                      ),
                      for (final bs in borderSwatches)
                        InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: busy
                              ? null
                              : () => setS(() {
                                    draft = draft.copyWith(borderColorHex: bs.hex);
                                    syncControllersFromDraft();
                                  }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: draft.borderColorHex.toUpperCase() ==
                                        bs.hex.toUpperCase()
                                    ? scheme.primary
                                    : scheme.outlineVariant,
                                width: draft.borderColorHex.toUpperCase() ==
                                        bs.hex.toUpperCase()
                                    ? 1.8
                                    : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 11,
                                  height: 11,
                                  decoration: BoxDecoration(
                                    color: _parseHexColor(bs.hex, Colors.grey),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  bs.label,
                                  style: Theme.of(ctx).textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  'Sheet Look',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      for (final isWhiteOpt in const [false, true]) ...[
                        if (isWhiteOpt) const SizedBox(width: 4),
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: busy
                                ? null
                                : () => setS(() {
                                      draft = isWhiteOpt
                                          ? ExcelFormattingOptions.normalWhite(
                                              fontFamily: draft.fontFamily,
                                              headerFontSize:
                                                  draft.headerFontSize,
                                              dataFontSize: draft.dataFontSize,
                                              borderMode: draft.borderMode,
                                              borderColorHex:
                                                  draft.borderColorHex,
                                            )
                                          : draft.copyWith(
                                              plainWhite: false,
                                              headerBgHex:
                                                  draft.headerBgHex == '#FFFFFF'
                                                      ? '#1D4ED8'
                                                      : draft.headerBgHex,
                                              headerTextHex:
                                                  draft.headerBgHex == '#FFFFFF'
                                                      ? '#FFFFFF'
                                                      : draft.headerTextHex,
                                            );
                                      syncControllersFromDraft();
                                    }),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: draft.plainWhite == isWhiteOpt
                                    ? scheme.primaryContainer
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    isWhiteOpt
                                        ? Icons.article_outlined
                                        : Icons.color_lens_outlined,
                                    size: 16,
                                    color: draft.plainWhite == isWhiteOpt
                                        ? scheme.onPrimaryContainer
                                        : scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      isWhiteOpt
                                          ? 'Normal White'
                                          : 'Colored Header',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight:
                                            draft.plainWhite == isWhiteOpt
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                        color: draft.plainWhite == isWhiteOpt
                                            ? scheme.onPrimaryContainer
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Header Color (Choose or Normal White)',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: ExcelHeaderColorPreset.presets.map((preset) {
                    final selected = (preset.isPlainWhite && draft.plainWhite) ||
                        (!preset.isPlainWhite &&
                            !draft.plainWhite &&
                            draft.headerBgHex.toUpperCase() ==
                                preset.bgHex.toUpperCase());
                    final bg = _parseHexColor(preset.bgHex, Colors.white);
                    final fg = _parseHexColor(preset.textHex, Colors.black);
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: busy
                          ? null
                          : () => setS(() {
                                if (preset.isPlainWhite) {
                                  draft = ExcelFormattingOptions.normalWhite(
                                    fontFamily: draft.fontFamily,
                                    headerFontSize: draft.headerFontSize,
                                    dataFontSize: draft.dataFontSize,
                                    borderMode: draft.borderMode,
                                    borderColorHex: draft.borderColorHex,
                                  );
                                } else {
                                  draft = draft.copyWith(
                                    plainWhite: false,
                                    headerBgHex: preset.bgHex,
                                    headerTextHex: preset.textHex,
                                  );
                                }
                                syncControllersFromDraft();
                              }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected
                                ? scheme.primary
                                : scheme.outlineVariant,
                            width: selected ? 2.2 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (selected) ...[
                              Icon(Icons.check_rounded, size: 15, color: fg),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              preset.name,
                              style: TextStyle(
                                color: fg,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                // Custom 2-Color Selector + Hex Code Input for Any Color
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Custom 2-Color & Hex Code Picker',
                        style: Theme.of(ctx).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final slot in const [
                            (idx: 0, label: 'Color 1: Header'),
                            (idx: 1, label: 'Color 2: Row Stripe'),
                            (idx: 2, label: 'Border Color'),
                          ])
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              avatar: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _parseHexColor(
                                    slot.idx == 0
                                        ? draft.headerBgHex
                                        : (slot.idx == 1
                                            ? draft.stripeBgHex
                                            : draft.borderColorHex),
                                    scheme.primary,
                                  ),
                                  border: Border.all(
                                    color: scheme.outlineVariant,
                                  ),
                                ),
                              ),
                              label: Text(slot.label),
                              selected: activeColorSlot == slot.idx,
                              onSelected: busy
                                  ? null
                                  : (_) => setS(() => activeColorSlot = slot.idx),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          for (final hex in customPaletteSwatches)
                            InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: busy ? null : () => applySelectedHex(hex),
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: _parseHexColor(hex, Colors.blue),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: activeHexCtrl.text.toUpperCase() ==
                                            hex.toUpperCase()
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                    width: activeHexCtrl.text.toUpperCase() ==
                                            hex.toUpperCase()
                                        ? 2.4
                                        : 1.0,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: activeHexCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: activeColorSlot == 0
                                    ? 'Color 1 Hex Code (#RRGGBB)'
                                    : (activeColorSlot == 1
                                        ? 'Color 2 Hex Code (#RRGGBB)'
                                        : 'Border Hex Code (#RRGGBB)'),
                                hintText: '#1D4ED8',
                                prefixIcon: const Icon(
                                  Icons.tag_rounded,
                                  size: 18,
                                ),
                              ),
                              onSubmitted: applySelectedHex,
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: busy
                                ? null
                                : () {
                                    final norm = ExcelFormattingOptions
                                        .normalizeHexColor(activeHexCtrl.text);
                                    if (norm == null) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Enter a valid 6-digit hex code like #1D4ED8',
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                    applySelectedHex(norm);
                                  },
                            child: const Text('Apply Hex'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Font Family (${ExcelFormattingOptions.fontPresets.length} Fonts)',
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ExcelFormattingOptions.fontPresets
                      .map(
                        (f) => ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            f,
                            style: AppTheme.excelTextStyleFor(f, fontSize: 12.5),
                          ),
                          selected: draft.fontFamily == f,
                          onSelected: busy
                              ? null
                              : (_) => setS(
                                    () => draft = draft.copyWith(fontFamily: f),
                                  ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 10),
                if (!draft.plainWhite)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Subtle Zebra Row Shading'),
                    value: draft.zebraStripes,
                    onChanged: busy
                        ? null
                        : (v) => setS(
                              () => draft = draft.copyWith(zebraStripes: v),
                            ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Text Size (${draft.dataFontSize} pt)',
                        style: Theme.of(ctx).textTheme.titleSmall,
                      ),
                    ),
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: (busy || draft.dataFontSize <= 6)
                          ? null
                          : () => setS(
                                () => draft = draft.copyWith(
                                  dataFontSize: draft.dataFontSize - 1,
                                  headerFontSize: draft.dataFontSize - 1,
                                ),
                              ),
                      icon: const Icon(Icons.remove_rounded, size: 17),
                    ),
                    const SizedBox(width: 4),
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: (busy || draft.dataFontSize >= 72)
                          ? null
                          : () => setS(
                                () => draft = draft.copyWith(
                                  dataFontSize: draft.dataFontSize + 1,
                                  headerFontSize: draft.dataFontSize + 1,
                                ),
                              ),
                      icon: const Icon(Icons.add_rounded, size: 17),
                    ),
                  ],
                ),
                Slider(
                  value: draft.dataFontSize.clamp(6, 48).toDouble(),
                  min: 6,
                  max: 48,
                  divisions: 42,
                  label: '${draft.dataFontSize} pt',
                  onChanged: busy
                      ? null
                      : (v) => setS(() {
                            final sz = v.round();
                            draft = draft.copyWith(
                              dataFontSize: sz,
                              headerFontSize: sz,
                            );
                          }),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final sz in ExcelFormattingOptions.fontSizePresets)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('$sz'),
                        selected: draft.dataFontSize == sz,
                        onSelected: busy
                            ? null
                            : (_) => setS(
                                  () => draft = draft.copyWith(
                                    dataFontSize: sz,
                                    headerFontSize: sz,
                                  ),
                                ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            setS(() => busy = true);
                            try {
                              final updated = await ref
                                  .read(workspaceProvider.notifier)
                                  .updateExcelFormatting(
                                    draft,
                                    applyToActiveWorkbook: preview != null,
                                  );
                              if (ctx.mounted) {
                                Navigator.pop(ctx, updated);
                              }
                            } catch (e) {
                              setS(() => busy = false);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.danger,
                                    content: Text('$e'),
                                  ),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    label: Text(
                      busy
                          ? 'Applying...'
                          : (preview != null
                              ? 'Apply Style to Sheet & Save Default'
                              : 'Save Default Excel Style'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  ).whenComplete(() {
    color1HexCtrl.dispose();
    color2HexCtrl.dispose();
    borderHexCtrl.dispose();
  });
}
