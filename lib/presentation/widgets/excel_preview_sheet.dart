import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_automation_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../providers/app_providers.dart';
import 'excel_charts_sheet.dart';
import 'excel_power_sheets.dart';
import 'google_drive_picker_sheet.dart';
import 'sheet_copilot_sheet.dart';

/// Opens the system file picker for `.xlsx` / `.csv` without Android MIME-type
/// filtering bugs, persists the file into app storage, parses it, and gives
/// immediate user feedback via SnackBar.
Future<ExcelWorkbookPreview?> pickAndUploadExcelWorkbook(
  BuildContext context,
  WidgetRef ref, {
  bool activateOnCurrentSession = false,
}) async {
  try {
    await ref.read(permissionServiceProvider).ensureStoragePermission();
    final picked = await FilePicker.pickFile(
      type: FileType.any,
    );
    if (picked == null) return null;

    final pickedBytes = await picked.readAsBytes().catchError((_) => Uint8List(0));
    final preview = await ref
        .read(workspaceProvider.notifier)
        .uploadWorkbookFromPickedFile(
          sourcePath: picked.path,
          bytes: pickedBytes.isNotEmpty ? pickedBytes : null,
          originalFileName: picked.name,
          activateOnCurrentSession: activateOnCurrentSession,
        );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text(
            'Loaded "${preview.fileName}" (${preview.activeSheet}) • '
            '${preview.totalDataRows} rows',
          ),
        ),
      );
    }
    return preview;
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text(e.message),
        ),
      );
    }
    return null;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not open Excel file: $e'),
        ),
      );
    }
    return null;
  }
}

/// Displays a full-screen interactive mobile spreadsheet viewer & editor for any
/// local or Google Drive `.xlsx` workbook (sticky headers & row numbers, tap cells
/// to edit, switch tabs, add rows, or sync edits back to Google Drive / Sheets).
Future<void> showExcelWorkbookPreviewSheet(
  BuildContext context,
  ExcelWorkbookPreview preview,
) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (ctx) => _ExcelWorkbookEditorSheet(initialPreview: preview),
    ),
  );
}

class _ExcelWorkbookEditorSheet extends ConsumerStatefulWidget {
  final ExcelWorkbookPreview initialPreview;

  const _ExcelWorkbookEditorSheet({required this.initialPreview});

  @override
  ConsumerState<_ExcelWorkbookEditorSheet> createState() =>
      _ExcelWorkbookEditorSheetState();
}

class _ExcelWorkbookEditorSheetState
    extends ConsumerState<_ExcelWorkbookEditorSheet> {
  late ExcelWorkbookPreview _preview;
  final _searchCtrl = TextEditingController();
  final _headerHScroll = ScrollController();
  final _bodyHScroll = ScrollController();
  final _vScroll = ScrollController();
  bool _syncingHScroll = false;
  int? _sortCol;
  PreviewSortOrder _sortOrder = PreviewSortOrder.original;
  bool _onlyIssues = false;
  bool _isBusy = false;
  bool _showSearchAndStats = false;

  @override
  void initState() {
    super.initState();
    _preview = widget.initialPreview;
    _headerHScroll.addListener(() {
      if (_syncingHScroll || !_bodyHScroll.hasClients) return;
      _syncingHScroll = true;
      _bodyHScroll.jumpTo(
        _headerHScroll.offset.clamp(0.0, _bodyHScroll.position.maxScrollExtent),
      );
      _syncingHScroll = false;
    });
    _bodyHScroll.addListener(() {
      if (_syncingHScroll || !_headerHScroll.hasClients) return;
      _syncingHScroll = true;
      _headerHScroll.jumpTo(
        _bodyHScroll.offset.clamp(0.0, _headerHScroll.position.maxScrollExtent),
      );
      _syncingHScroll = false;
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _headerHScroll.dispose();
    _bodyHScroll.dispose();
    _vScroll.dispose();
    super.dispose();
  }

  Future<void> _switchTab(String tabName) async {
    setState(() => _isBusy = true);
    try {
      await ref
          .read(workspaceProvider.notifier)
          .loadWorkbookFromPath(_preview.filePath, preferredSheet: tabName);
      final updated = ref.read(workspaceProvider).excelPreview;
      if (mounted && updated != null) {
        setState(() => _preview = updated);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _showRowActionsSheet({
    required int displayRowNumber,
    required int sheetRowIndex,
  }) async {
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
              'Row $displayRowNumber Actions',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.copy_all_rounded, color: AppTheme.primary),
              title: const Text('Duplicate Row Below'),
              subtitle: const Text('Clone this row for quick repeat entry'),
              onTap: () => Navigator.pop(ctx, 'duplicate'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.delete_outline_rounded, color: AppTheme.danger),
              title: const Text('Delete Row'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      final updated = action == 'duplicate'
          ? await ref
              .read(workspaceProvider.notifier)
              .duplicateSheetRow(sheetRowIndex)
          : await ref
              .read(workspaceProvider.notifier)
              .deleteSheetRow(sheetRowIndex);
      if (mounted) {
        setState(() => _preview = updated);
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text(
              action == 'duplicate'
                  ? 'Duplicated Row $displayRowNumber'
                  : 'Deleted Row $displayRowNumber',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _addColumnDialog() async {
    final hdrCtrl = TextEditingController();
    final defCtrl = TextEditingController();
    final ok = await showMobileBottomSheet<bool>(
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
              'Add New Column',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: hdrCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Column Header (e.g. Discount, Remarks)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: defCtrl,
              decoration: const InputDecoration(
                labelText: 'Default Value for Existing Rows (Optional)',
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add Column'),
              ),
            ),
          ],
        ),
      ),
    );
    final header = hdrCtrl.text.trim();
    final defVal = defCtrl.text.trim();
    hdrCtrl.dispose();
    defCtrl.dispose();
    if (ok != true || header.isEmpty || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      final updated = await ref
          .read(workspaceProvider.notifier)
          .addColumnToActiveSheet(header, defaultValue: defVal);
      if (mounted) setState(() => _preview = updated);
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _showColumnActionsSheet(int colIndex) async {
    final colCount = _preview.headers.length;
    final letter = ExcelService.indexToColumnLetter(colIndex);
    final rawHeader = colIndex < _preview.headers.length
        ? _preview.headers[colIndex].trim()
        : '';
    final label = rawHeader.isEmpty ? 'Col $letter' : '$letter • $rawHeader';
    final canDelete = colCount > 1;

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
              'Column $label',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.edit_outlined, color: AppTheme.primary),
              title: const Text('Rename Column Header'),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.sort_rounded),
              title: const Text('Sort Ascending (A → Z)'),
              onTap: () => Navigator.pop(ctx, 'sort_asc'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.view_column_outlined),
              title: const Text('Add New Column'),
              onTap: () => Navigator.pop(ctx, 'add'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: canDelete,
              leading: Icon(
                Icons.delete_outline_rounded,
                color: canDelete ? AppTheme.danger : null,
              ),
              title: Text(
                'Delete Column',
                style: TextStyle(
                  color: canDelete ? AppTheme.danger : null,
                ),
              ),
              subtitle: Text(
                canDelete
                    ? 'Remove "$label" from this tab'
                    : 'Keep at least one column in the sheet',
              ),
              onTap: canDelete ? () => Navigator.pop(ctx, 'delete') : null,
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'rename') {
      await _editCellDialog(
        rowIndex: _preview.headerRowIndex,
        colIndex: colIndex,
        currentValue: rawHeader,
        title: 'Edit Header (Col $letter)',
      );
    } else if (action == 'sort_asc') {
      setState(() {
        _showSearchAndStats = true;
        _sortCol = colIndex;
        _sortOrder = PreviewSortOrder.asc;
      });
    } else if (action == 'add') {
      await _addColumnDialog();
    } else if (action == 'delete') {
      await _confirmAndDeleteColumn(colIndex);
    }
  }

  Future<void> _confirmAndDeleteColumn(int colIndex) async {
    final letter = ExcelService.indexToColumnLetter(colIndex);
    final rawHeader = colIndex < _preview.headers.length
        ? _preview.headers[colIndex].trim()
        : '';
    final label = rawHeader.isEmpty ? 'Col $letter' : '$letter • $rawHeader';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Column $label?'),
        content: Text(
          'This removes column "$label" and all its cells from "${_preview.activeSheet}".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Column'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      final updated = await ref
          .read(workspaceProvider.notifier)
          .deleteColumnFromActiveSheet(colIndex);
      if (!mounted) return;
      setState(() {
        _preview = updated;
        if (_sortCol != null && _sortCol! >= updated.headers.length) {
          _sortCol = null;
          _sortOrder = PreviewSortOrder.original;
        }
      });
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text('Deleted column "$label"'),
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _deleteColumnPickerDialog() async {
    final colCount = _preview.headers.length;
    if (colCount <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.warning,
          content: Text('Keep at least one column in the sheet.'),
        ),
      );
      return;
    }
    final picked = await showMobileBottomSheet<int>(
      context: context,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.s16,
                AppTheme.s8,
                AppTheme.s16,
                AppTheme.s8,
              ),
              child: Text(
                'Delete Column',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.all(AppTheme.s16),
                itemCount: colCount,
                itemBuilder: (_, c) {
                  final letter = ExcelService.indexToColumnLetter(c);
                  final name = _preview.headers[c].trim();
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppTheme.danger,
                    ),
                    title: Text(
                      name.isEmpty ? 'Column $letter' : '$letter • $name',
                    ),
                    onTap: () => Navigator.pop(ctx, c),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      await _confirmAndDeleteColumn(picked);
    }
  }

  Future<void> _addNewTabDialog() async {
    final tabCtrl = TextEditingController(
      text: 'Tab_${_preview.sheetNames.length + 1}',
    );
    final ok = await showMobileBottomSheet<bool>(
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
              'Add Worksheet Tab',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: tabCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'New Tab Name (e.g. Feb_2026, Branch_2)',
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.tab_rounded),
                label: const Text('Create Tab'),
              ),
            ),
          ],
        ),
      ),
    );
    final name = tabCtrl.text.trim();
    tabCtrl.dispose();
    if (ok != true || name.isEmpty || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      final updated = await ref
          .read(workspaceProvider.notifier)
          .addSheetTabAndSelect(
            tabName: name,
            headers: _preview.headers,
          );
      if (mounted) setState(() => _preview = updated);
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _editCellDialog({
    required int rowIndex,
    required int colIndex,
    required String currentValue,
    required String title,
  }) async {
    final updated = await showMobileBottomSheet<String>(
      context: context,
      builder: (_) => _EditCellSheet(
        title: title,
        initialValue: currentValue,
      ),
    );
    if (updated == null || !mounted) return;

    HapticFeedback.lightImpact();
    setState(() => _isBusy = true);
    try {
      final refreshed =
          await ref.read(workspaceProvider.notifier).updateWorkbookCellAndSync(
                rowIndex: rowIndex,
                colIndex: colIndex,
                newValue: updated.trim(),
                sheetName: _preview.activeSheet,
              );
      if (mounted) {
        setState(() => _preview = refreshed);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _addRowDialog() async {
    final colCount = _preview.headers.isNotEmpty
        ? _preview.headers.length
        : (_preview.sampleRows.isNotEmpty ? _preview.sampleRows.first.length : 3);
    final autoSvc = ref.read(excelAutomationServiceProvider);
    final ctrls = List.generate(
      colCount,
      (c) => TextEditingController(
        text: autoSvc.suggestNextValueForColumn(_preview, c),
      ),
    );
    final choicesPerCol = List.generate(
      colCount,
      (c) => autoSvc.suggestTopChoicesForColumn(_preview, c),
    );
    final confirmed = await showMobileBottomSheet<bool>(
      context: context,
      builder: (dCtx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(dCtx).height * 0.80,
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
                  const Icon(Icons.playlist_add_rounded, color: AppTheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Add Row (${_preview.activeSheet})',
                      style: Theme.of(dCtx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(dCtx, false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (var c = 0; c < colCount; c++) ...[
                TextField(
                  controller: ctrls[c],
                  decoration: InputDecoration(
                    labelText: c < _preview.headers.length &&
                            _preview.headers[c].trim().isNotEmpty
                        ? '${ExcelService.indexToColumnLetter(c)} • ${_preview.headers[c].trim()}'
                        : 'Column ${ExcelService.indexToColumnLetter(c)}',
                  ),
                ),
                if (choicesPerCol[c].isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: choicesPerCol[c]
                        .map(
                          (choice) => ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(choice, style: const TextStyle(fontSize: 12)),
                            onPressed: () => ctrls[c].text = choice,
                          ),
                        )
                        .toList(),
                  ),
                ],
                if (c < colCount - 1) const SizedBox(height: 10),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(dCtx, false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(dCtx, true),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add Row'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) {
      for (final c in ctrls) {
        c.dispose();
      }
      return;
    }

    final values = <String, String>{};
    for (var c = 0; c < colCount; c++) {
      final v = ctrls[c].text.trim();
      if (v.isNotEmpty) {
        values[ExcelService.indexToColumnLetter(c)] = v;
      }
      ctrls[c].dispose();
    }
    if (values.isEmpty) return;

    setState(() => _isBusy = true);
    try {
      final refreshed =
          await ref.read(workspaceProvider.notifier).addManualWorkbookRow(
                columnValues: values,
                sheetName: _preview.activeSheet,
              );
      if (mounted) {
        setState(() => _preview = refreshed);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _pickColumnsToNewExcelDialog() async {
    final colCount = _preview.headers.isNotEmpty
        ? _preview.headers.length
        : (_preview.sampleRows.isNotEmpty ? _preview.sampleRows.first.length : 0);
    if (colCount == 0) return;

    final selectedCols = <int>{for (var c = 0; c < colCount; c++) c};
    final baseName = ExcelService.cleanDisplayTitle(_preview.fileName);
    final titleCtrl = TextEditingController(
      text: '${baseName.isEmpty ? 'Sheet' : baseName}_Selected',
    );
    var creating = false;

    final createdPreview = await showMobileBottomSheet<ExcelWorkbookPreview?>(
      context: context,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setSheetState) {
          final scheme = Theme.of(sCtx).colorScheme;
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
                    Icon(Icons.view_column_rounded, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Create New Excel (Pick Columns)',
                        style: Theme.of(sCtx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: creating ? null : () => Navigator.pop(sCtx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Selected ${selectedCols.length}/$colCount columns (${_preview.totalDataRows} rows)',
                        style: Theme.of(sCtx).textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: creating
                          ? null
                          : () => setSheetState(() {
                                selectedCols
                                  ..clear()
                                  ..addAll(List.generate(colCount, (i) => i));
                              }),
                      child: const Text('All'),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: creating
                          ? null
                          : () => setSheetState(() => selectedCols.clear()),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(sCtx).height * 0.34,
                  ),
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: List.generate(colCount, (c) {
                        final ltr = ExcelService.indexToColumnLetter(c);
                        final header = c < _preview.headers.length &&
                                _preview.headers[c].trim().isNotEmpty
                            ? _preview.headers[c].trim()
                            : 'Column $ltr';
                        final isSelected = selectedCols.contains(c);
                        return FilterChip(
                          selected: isSelected,
                          label: Text('$ltr • $header'),
                          onSelected: creating
                              ? null
                              : (v) => setSheetState(() {
                                    if (v) {
                                      selectedCols.add(c);
                                    } else {
                                      selectedCols.remove(c);
                                    }
                                  }),
                        );
                      }),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  enabled: !creating,
                  decoration: const InputDecoration(
                    labelText: 'New Excel File Name',
                    prefixIcon: Icon(Icons.description_outlined),
                    suffixText: '.xlsx',
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: creating || selectedCols.isEmpty
                        ? null
                        : () async {
                            setSheetState(() => creating = true);
                            try {
                              final sortedCols = selectedCols.toList()..sort();
                              final out = await ref
                                  .read(workspaceProvider.notifier)
                                  .createNewWorkbookFromColumns(
                                    sourceFilePath: _preview.filePath,
                                    sourceSheetName: _preview.activeSheet,
                                    selectedColumnIndices: sortedCols,
                                    newTitle: titleCtrl.text.trim().isEmpty
                                        ? '${baseName}_Selected'
                                        : titleCtrl.text.trim(),
                                  );
                              if (sCtx.mounted) Navigator.pop(sCtx, out);
                            } catch (e) {
                              setSheetState(() => creating = false);
                              if (sCtx.mounted) {
                                ScaffoldMessenger.of(sCtx).showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.danger,
                                    content: Text('$e'),
                                  ),
                                );
                              }
                            }
                          },
                    icon: const Icon(Icons.library_add_check_rounded),
                    label: Text('Create New Excel (${selectedCols.length} cols)'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    titleCtrl.dispose();
    if (createdPreview != null && mounted) {
      setState(() => _preview = createdPreview);
    }
  }

  Future<void> _shareWorkbook() async {
    final updated = await shareExcelWorkbookSheet(
      context,
      ref,
      preview: _preview,
    );
    if (updated != null && mounted) {
      setState(() => _preview = updated);
    }
  }

  Future<void> _showExcelToolsDrawer({
    required bool isDriveLinked,
    required List<List<String>> filteredRows,
    required int colCount,
  }) async {
    final parentCtx = context;
    final messenger = ScaffoldMessenger.of(parentCtx);

    Future<void> runTool(
      BuildContext drawerCtx,
      Future<void> Function() action,
    ) async {
      Navigator.pop(drawerCtx);
      await action();
    }

    await showMobileBottomSheet<void>(
      context: parentCtx,
      builder: (drawerCtx) {
        final fmt = ref.read(appSettingsProvider).excelFormatting;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(drawerCtx).height * 0.82,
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
                    const Icon(Icons.tune_rounded, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Excel Tools & Style',
                        style: Theme.of(drawerCtx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(drawerCtx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Style & Layout',
                  style: Theme.of(drawerCtx).textTheme.labelLarge,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Excel Font & Header Style'),
                  subtitle: Text(
                    '${fmt.fontFamily} • ${fmt.plainWhite ? 'Normal White' : 'Colored Header'}',
                  ),
                  onTap: () => runTool(drawerCtx, () async {
                    final updated = await showExcelFormattingSheet(
                      parentCtx,
                      ref,
                      preview: _preview,
                    );
                    if (updated != null && mounted) {
                      setState(() => _preview = updated);
                      messenger.showSnackBar(
                        const SnackBar(
                          backgroundColor: AppTheme.accent,
                          content: Text('Excel font & header style applied!'),
                        ),
                      );
                    }
                  }),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.tab_rounded),
                  title: const Text('Add New Tab'),
                  subtitle: Text('Current tab: ${_preview.activeSheet}'),
                  onTap: () => runTool(drawerCtx, _addNewTabDialog),
                ),
                if (colCount > 0) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.view_column_outlined),
                    title: const Text('Add New Column'),
                    onTap: () => runTool(drawerCtx, _addColumnDialog),
                  ),
                  if (colCount > 1)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.delete_sweep_outlined,
                        color: AppTheme.danger,
                      ),
                      title: const Text('Delete Column'),
                      subtitle: const Text(
                        'Remove an unwanted column from this tab',
                      ),
                      onTap: () => runTool(
                        drawerCtx,
                        _deleteColumnPickerDialog,
                      ),
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.library_add_outlined),
                    title: const Text('Pick Cols → New Excel'),
                    subtitle: const Text(
                      'Copy only selected columns into a clean file',
                    ),
                    onTap: () => runTool(
                      drawerCtx,
                      _pickColumnsToNewExcelDialog,
                    ),
                  ),
                  const Divider(height: 18),
                  Text(
                    'Clean, Formulas & Entry',
                    style: Theme.of(drawerCtx).textTheme.labelLarge,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.functions_rounded),
                    title: const Text('Auto Formulas & Totals'),
                    subtitle: const Text('Sum, Average, Total Row or custom'),
                    onTap: () => runTool(drawerCtx, () async {
                      final updated = await showFormulaToolsSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (updated != null && mounted) {
                        setState(() => _preview = updated);
                      }
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cleaning_services_rounded),
                    title: const Text('Magic Clean'),
                    subtitle: const Text(
                      'Remove duplicates, fix dates & currency',
                    ),
                    onTap: () => runTool(drawerCtx, () async {
                      final res = await showMagicCleanSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (res == null || !mounted) return;
                      setState(() => _preview = res.preview);
                      messenger.showSnackBar(
                        SnackBar(
                          backgroundColor: AppTheme.accent,
                          content: Text(
                            'Magic Clean: ${res.duplicatesRemoved} dupes removed, ${res.totalChanges} fixes!',
                          ),
                        ),
                      );
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.format_color_fill_rounded),
                    title: const Text('Fill / Find & Replace'),
                    onTap: () => runTool(drawerCtx, () async {
                      final res = await showBulkFillAndReplaceSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (res == null || !mounted) return;
                      setState(() => _preview = res.preview);
                      messenger.showSnackBar(
                        SnackBar(
                          backgroundColor: AppTheme.accent,
                          content: Text('Updated ${res.affectedCells} cells.'),
                        ),
                      );
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.mic_rounded),
                    title: const Text('Voice Dictate Row'),
                    onTap: () => runTool(drawerCtx, () async {
                      final updated = await showVoiceToRowSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (updated != null && mounted) {
                        setState(() => _preview = updated);
                      }
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.content_paste_go_rounded),
                    title: const Text('Paste Text to Excel'),
                    onTap: () => runTool(drawerCtx, () async {
                      final updated = await showPasteTextToExcelSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (updated != null && mounted) {
                        setState(() => _preview = updated);
                      }
                    }),
                  ),
                  const Divider(height: 18),
                  Text(
                    'Reports, Charts, AI & Drive',
                    style: Theme.of(drawerCtx).textTheme.labelLarge,
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.auto_awesome_rounded),
                    title: const Text('Ask Sheet AI (Copilot)'),
                    onTap: () => runTool(drawerCtx, () async {
                      await showSheetCopilotModal(
                        parentCtx,
                        preview: _preview,
                        onApplyFilter: (q) => setState(() {
                          _showSearchAndStats = true;
                          _searchCtrl.text = q;
                        }),
                        onApplySort: (col, asc) => setState(() {
                          _showSearchAndStats = true;
                          _sortCol = col;
                          _sortOrder = asc
                              ? PreviewSortOrder.asc
                              : PreviewSortOrder.desc;
                        }),
                      );
                      final latest = ref.read(workspaceProvider).excelPreview;
                      if (mounted && latest != null) {
                        setState(() => _preview = latest);
                      }
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.pie_chart_outline_rounded),
                    title: const Text('Visual Charts (Bar / Line / Pie)'),
                    onTap: () => runTool(
                      drawerCtx,
                      () => showExcelChartsSheet(parentCtx, preview: _preview),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.bar_chart_rounded),
                    title: const Text('Pivot Insights Summary'),
                    onTap: () => runTool(drawerCtx, () async {
                      final updated = await showPivotInsightsSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (updated != null && mounted) {
                        setState(() => _preview = updated);
                      }
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.compare_arrows_rounded),
                    title: const Text('Compare / VLOOKUP'),
                    onTap: () => runTool(drawerCtx, () async {
                      final updated = await showCompareTwoSheetsSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (updated != null && mounted) {
                        setState(() => _preview = updated);
                      }
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.call_merge_rounded),
                    title: const Text('Merge or Split Tabs'),
                    onTap: () => runTool(drawerCtx, () async {
                      final updated = await showMergeOrSplitWorkbooksSheet(
                        parentCtx,
                        ref,
                        _preview,
                      );
                      if (updated != null && mounted) {
                        setState(() => _preview = updated);
                      }
                    }),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.ios_share_rounded),
                    title: const Text('Export Filtered Summary'),
                    onTap: () => runTool(
                      drawerCtx,
                      () => showExportFilteredSheet(
                        parentCtx,
                        ref,
                        _preview,
                        filteredRows,
                      ),
                    ),
                  ),
                ],
                if (isDriveLinked)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cloud_upload_outlined),
                    title: const Text('Sync Drive (.xlsx)'),
                    onTap: () => runTool(
                      drawerCtx,
                      () => _syncDrive(convertToGoogleSheet: false),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _syncDrive({required bool convertToGoogleSheet}) async {
    setState(() => _isBusy = true);
    try {
      await ref.read(workspaceProvider.notifier).syncActiveWorkbookToGoogleDrive(
            convertToGoogleSheet: convertToGoogleSheet,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text(
            convertToGoogleSheet
                ? 'Converted Excel to Google Sheet in Drive!'
                : 'Saved & synced Excel edits to Google Drive!',
          ),
        ),
      );
      if (convertToGoogleSheet) {
        Navigator.pop(context);
      }
    } on GoogleAuthException catch (e) {
      if (!mounted) return;
      if (e.requiresScopeAuthorization) {
        await showGoogleDrivePickerSheet(context, ref);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppTheme.danger, content: Text(e.message)),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ws = ref.watch(workspaceProvider);
    final fmt = ref.watch(
      appSettingsProvider.select((s) => s.excelFormatting),
    );
    final googleCfg = ws.googleExcelConfig;
    final isDriveLinked =
        googleCfg != null && googleCfg.localMirrorPath == _preview.filePath;
    final headerBgColor = fmt.plainWhite
        ? scheme.surface
        : parseExcelHexColor(fmt.headerBgHex, scheme.primary);
    final headerFgColor = fmt.plainWhite
        ? scheme.onSurface
        : parseExcelHexColor(fmt.headerTextHex, Colors.white);
    final previewSerif = fmt.fontFamily.toLowerCase().contains('times') ||
        fmt.fontFamily.toLowerCase().contains('georgia') ||
        fmt.fontFamily.toLowerCase().contains('cambria');
    final colCount = _preview.headers.isNotEmpty
        ? _preview.headers.length
        : (_preview.sampleRows.isNotEmpty ? _preview.sampleRows.first.length : 0);
    final autoSvc = ref.read(excelAutomationServiceProvider);
    final excelSvc = ref.read(excelServiceProvider);
    final evaluatedRows = autoSvc.evaluateSheetValues(_preview);
    final summaries = autoSvc.computeColumnSummaries(_preview);
    final numericStats = summaries.where((s) => s.hasNumericData).toList();
    final audit = autoSvc.auditSheetCells(_preview);
    final filtered = autoSvc.filterAndSortPreviewRows(
      _preview,
      searchQuery: _searchCtrl.text,
      sortColumnIndex: _sortCol,
      sortOrder: _sortOrder,
      onlyFlaggedRowIndices: _onlyIssues ? audit.flaggedRowIndices : null,
      overrideDisplayRows: evaluatedRows,
    );

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _preview.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            Text(
              '${_preview.activeSheet} • ${_preview.totalDataRows} rows • $colCount cols${isDriveLinked ? ' • Drive Synced' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          if (excelSvc.canUndo)
            IconButton(
              tooltip: 'Undo last edit',
              onPressed: _isBusy
                  ? null
                  : () async {
                      setState(() => _isBusy = true);
                      try {
                        final u = await ref
                            .read(workspaceProvider.notifier)
                            .undoActiveWorkbookEdit();
                        if (mounted && u != null) {
                          setState(() => _preview = u);
                        }
                      } finally {
                        if (mounted) setState(() => _isBusy = false);
                      }
                    },
              icon: const Icon(Icons.undo_rounded, size: 20),
            ),
          if (excelSvc.canRedo)
            IconButton(
              tooltip: 'Redo edit',
              onPressed: _isBusy
                  ? null
                  : () async {
                      setState(() => _isBusy = true);
                      try {
                        final u = await ref
                            .read(workspaceProvider.notifier)
                            .redoActiveWorkbookEdit();
                        if (mounted && u != null) {
                          setState(() => _preview = u);
                        }
                      } finally {
                        if (mounted) setState(() => _isBusy = false);
                      }
                    },
              icon: const Icon(Icons.redo_rounded, size: 20),
            ),
          if (colCount > 0) ...[
            IconButton(
              tooltip: _showSearchAndStats
                  ? 'Hide search & totals'
                  : 'Search, sort & totals',
              onPressed: () => setState(
                () => _showSearchAndStats = !_showSearchAndStats,
              ),
              icon: Icon(
                _showSearchAndStats
                    ? Icons.search_off_rounded
                    : Icons.search_rounded,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: 'Visual Charts',
              onPressed: _isBusy
                  ? null
                  : () => showExcelChartsSheet(context, preview: _preview),
              icon: const Icon(Icons.bar_chart_rounded, size: 20),
            ),
            IconButton(
              tooltip: 'Ask Sheet AI (Copilot)',
              onPressed: _isBusy
                  ? null
                  : () async {
                      await showSheetCopilotModal(
                        context,
                        preview: _preview,
                        onApplyFilter: (q) => setState(() {
                          _showSearchAndStats = true;
                          _searchCtrl.text = q;
                        }),
                        onApplySort: (col, asc) => setState(() {
                          _showSearchAndStats = true;
                          _sortCol = col;
                          _sortOrder = asc
                              ? PreviewSortOrder.asc
                              : PreviewSortOrder.desc;
                        }),
                      );
                      final latest = ref.read(workspaceProvider).excelPreview;
                      if (mounted && latest != null) {
                        setState(() => _preview = latest);
                      }
                    },
              icon: const Icon(Icons.auto_awesome_rounded, size: 20),
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          if (_preview.sheetNames.isNotEmpty)
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.55),
                  ),
                ),
              ),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _preview.sheetNames.length + 1,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  if (idx == _preview.sheetNames.length) {
                    return Center(
                      child: ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.add_rounded, size: 15),
                        label: const Text('Tab'),
                        onPressed: _isBusy ? null : _addNewTabDialog,
                      ),
                    );
                  }
                  final tab = _preview.sheetNames[idx];
                  return Center(
                    child: ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(tab),
                      selected: tab == _preview.activeSheet,
                      onSelected: _isBusy ? null : (_) => _switchTab(tab),
                    ),
                  );
                },
              ),
            ),
          // Optional Search, Sort, Issues & Totals bar
          if (colCount > 0 && _showSearchAndStats)
            Container(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.s16,
                8,
                AppTheme.s16,
                8,
              ),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.25),
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.55),
                  ),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Search rows...',
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 18),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(
                                      Icons.clear_rounded,
                                      size: 16,
                                    ),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() {});
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: Icon(
                          _sortOrder == PreviewSortOrder.desc
                              ? Icons.arrow_downward_rounded
                              : Icons.sort_rounded,
                          size: 16,
                        ),
                        label: Text(
                          _sortOrder == PreviewSortOrder.original
                              ? 'Sort'
                              : (_sortOrder == PreviewSortOrder.asc
                                  ? 'A→Z'
                                  : 'Z→A'),
                        ),
                        onPressed: () {
                          setState(() {
                            _sortCol ??= 0;
                            _sortOrder = switch (_sortOrder) {
                              PreviewSortOrder.original => PreviewSortOrder.asc,
                              PreviewSortOrder.asc => PreviewSortOrder.desc,
                              PreviewSortOrder.desc =>
                                PreviewSortOrder.original,
                            };
                          });
                        },
                      ),
                    ],
                  ),
                  if (audit.totalIssues > 0) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        FilterChip(
                          selected: _onlyIssues,
                          label: Text(
                            'Issues (${audit.flaggedRowIndices.length})',
                          ),
                          onSelected: (v) => setState(() => _onlyIssues = v),
                        ),
                      ],
                    ),
                  ],
                  if (numericStats.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 30,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: numericStats.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 6),
                        itemBuilder: (_, idx) {
                          final st = numericStats[idx];
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              '${st.header}: Σ ${ExcelAutomationService.formatCompactNumber(st.sum)} • Avg ${ExcelAutomationService.formatCompactNumber(st.average)}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_isBusy) const LinearProgressIndicator(minHeight: 2.5),
          Expanded(
            child: colCount == 0
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Text('This worksheet tab is currently empty.'),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, tableBox) {
                      final headerFontPx =
                          (fmt.headerFontSize + 1.5).clamp(11.5, 16.0);
                      final dataFontPx =
                          (fmt.dataFontSize + 1.5).clamp(11.5, 16.0);
                      const rowNumWidth = 44.0;
                      final availDataW =
                          math.max(120.0, tableBox.maxWidth - rowNumWidth);
                      final rawWidths = List<double>.generate(colCount, (c) {
                        final hText = c < _preview.headers.length
                            ? '${ExcelService.indexToColumnLetter(c)} • ${_preview.headers[c].trim()}'
                            : ExcelService.indexToColumnLetter(c);
                        var maxLen = hText.length;
                        for (final row in filtered.rows) {
                          if (c < row.length &&
                              row[c].trim().length > maxLen) {
                            maxLen = row[c].trim().length;
                          }
                        }
                        return (maxLen * 8.4 + 28).clamp(92.0, 230.0);
                      });
                      final totalRaw =
                          rawWidths.fold<double>(0, (s, w) => s + w);
                      final extraPerCol = (totalRaw < availDataW && colCount > 0)
                          ? (availDataW - totalRaw) / colCount
                          : 0.0;
                      final colWidths = [
                        for (var c = 0; c < colCount; c++)
                          rawWidths[c] + extraPerCol,
                      ];
                      final totalDataW =
                          colWidths.fold<double>(0, (s, w) => s + w);

                      const headerHeight = 46.0;
                      final rowHeights = List<double>.generate(
                        filtered.rows.length,
                        (r) {
                          var maxLines = 1;
                          for (var c = 0; c < colCount; c++) {
                            final val = c < filtered.rows[r].length
                                ? filtered.rows[r][c]
                                : '';
                            final charsPerLine =
                                math.max(6, ((colWidths[c] - 20) / 8.0).floor());
                            final est =
                                (val.trim().length / charsPerLine).ceil();
                            if (est > maxLines) maxLines = est;
                          }
                          return (26.0 + maxLines.clamp(1, 3) * 18.0)
                              .clamp(46.0, 96.0);
                        },
                      );

                      final gridBorder = BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.65),
                        width: 0.8,
                      );

                      return Column(
                        children: [
                          // Sticky Header Row
                          Container(
                            height: headerHeight,
                            decoration: BoxDecoration(
                              color: fmt.plainWhite
                                  ? scheme.surface
                                  : headerBgColor.withValues(alpha: 0.94),
                              border: Border(bottom: gridBorder),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: rowNumWidth,
                                  height: headerHeight,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    border: Border(right: gridBorder),
                                  ),
                                  child: _ExcelCellBox(
                                    text: '#',
                                    isHeader: true,
                                    headerColorOverride: headerFgColor,
                                    fontFamilyOverride:
                                        previewSerif ? 'serif' : null,
                                    fontSizeOverride: headerFontPx,
                                    alignCenter: true,
                                  ),
                                ),
                                Expanded(
                                  child: SingleChildScrollView(
                                    controller: _headerHScroll,
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        for (var i = 0; i < colCount; i++)
                                          InkWell(
                                            onTap: _isBusy
                                                ? null
                                                : () =>
                                                    _showColumnActionsSheet(i),
                                            onLongPress: _isBusy
                                                ? null
                                                : () => setState(() {
                                                      _sortCol = i;
                                                      _sortOrder = _sortOrder ==
                                                              PreviewSortOrder
                                                                  .asc
                                                          ? PreviewSortOrder
                                                              .desc
                                                          : PreviewSortOrder
                                                              .asc;
                                                    }),
                                            child: Container(
                                              width: colWidths[i],
                                              height: headerHeight,
                                              alignment: Alignment.centerLeft,
                                              decoration: BoxDecoration(
                                                border: Border(
                                                  right: i < colCount - 1
                                                      ? gridBorder
                                                      : BorderSide.none,
                                                ),
                                              ),
                                              child: _ExcelCellBox(
                                                text: () {
                                                  final ltr = ExcelService
                                                      .indexToColumnLetter(i);
                                                  final h = i <
                                                          _preview
                                                              .headers.length
                                                      ? _preview.headers[i]
                                                          .trim()
                                                      : '';
                                                  return h.isEmpty
                                                      ? ltr
                                                      : '$ltr • $h';
                                                }(),
                                                isHeader: true,
                                                headerColorOverride:
                                                    headerFgColor,
                                                fontFamilyOverride: previewSerif
                                                    ? 'serif'
                                                    : null,
                                                fontSizeOverride: headerFontPx,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Scrollable Body with Sticky Row Numbers
                          Expanded(
                            child: filtered.rows.isEmpty
                                ? Center(
                                    child: Text(
                                      _searchCtrl.text.isNotEmpty
                                          ? 'No matching rows found.'
                                          : 'No rows yet. Tap "Add Row" below.',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                  )
                                : Scrollbar(
                                    controller: _vScroll,
                                    child: SingleChildScrollView(
                                      controller: _vScroll,
                                      scrollDirection: Axis.vertical,
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          // Sticky Row Numbers Column
                                          SizedBox(
                                            width: rowNumWidth,
                                            child: Column(
                                              children: [
                                                for (var r = 0;
                                                    r < filtered.rows.length;
                                                    r++)
                                                  InkWell(
                                                    onTap: _isBusy
                                                        ? null
                                                        : () =>
                                                            _showRowActionsSheet(
                                                              displayRowNumber:
                                                                  r + 1,
                                                              sheetRowIndex:
                                                                  filtered
                                                                          .sheetRowIndices[
                                                                      r],
                                                            ),
                                                    child: Container(
                                                      width: rowNumWidth,
                                                      height: rowHeights[r],
                                                      alignment:
                                                          Alignment.center,
                                                      decoration: BoxDecoration(
                                                        color: r.isOdd
                                                            ? scheme
                                                                .surfaceContainerHighest
                                                                .withValues(
                                                                    alpha: 0.35)
                                                            : scheme.surface,
                                                        border: Border(
                                                          right: gridBorder,
                                                          bottom: gridBorder,
                                                        ),
                                                      ),
                                                      child: _ExcelCellBox(
                                                        text: '${r + 1}',
                                                        isRowNumber: true,
                                                        fontSizeOverride:
                                                            dataFontPx,
                                                        alignCenter: true,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          // Horizontally Scrollable Data Cells
                                          Expanded(
                                            child: SingleChildScrollView(
                                              controller: _bodyHScroll,
                                              scrollDirection: Axis.horizontal,
                                              child: SizedBox(
                                                width: totalDataW,
                                                child: Column(
                                                  children: [
                                                    for (var r = 0;
                                                        r <
                                                            filtered
                                                                .rows.length;
                                                        r++)
                                                      Container(
                                                        height: rowHeights[r],
                                                        decoration:
                                                            BoxDecoration(
                                                          color: r.isOdd
                                                              ? scheme
                                                                  .surfaceContainerHighest
                                                                  .withValues(
                                                                      alpha:
                                                                          0.22)
                                                              : scheme.surface,
                                                          border: Border(
                                                            bottom: gridBorder,
                                                          ),
                                                        ),
                                                        child: Row(
                                                          children: [
                                                            for (var c = 0;
                                                                c < colCount;
                                                                c++)
                                                              () {
                                                                final sheetRowIdx =
                                                                    filtered
                                                                        .sheetRowIndices[r];
                                                                final origIdx =
                                                                    _preview
                                                                        .sampleRowSheetIndices
                                                                        .indexOf(
                                                                  sheetRowIdx,
                                                                );
                                                                final issue =
                                                                    origIdx >= 0
                                                                        ? audit
                                                                            .cellIssues['$origIdx:$c']
                                                                        : null;
                                                                final displayVal = c <
                                                                        filtered
                                                                            .rows[r]
                                                                            .length
                                                                    ? filtered
                                                                            .rows[r]
                                                                        [c]
                                                                    : '';
                                                                final rawEditableVal = (origIdx >=
                                                                            0 &&
                                                                        origIdx <
                                                                            _preview
                                                                                .sampleRows
                                                                                .length &&
                                                                        c <
                                                                            _preview
                                                                                .sampleRows[origIdx]
                                                                                .length)
                                                                    ? _preview
                                                                            .sampleRows[origIdx]
                                                                        [c]
                                                                    : displayVal;
                                                                final isFormulaCell =
                                                                    rawEditableVal
                                                                        .trim()
                                                                        .startsWith(
                                                                            '=');
                                                                final tintColor =
                                                                    switch (
                                                                        issue) {
                                                                  CellIssueType
                                                                        .blank ||
                                                                  CellIssueType
                                                                        .negative ||
                                                                  CellIssueType
                                                                        .thresholdViolation =>
                                                                    AppTheme
                                                                        .danger
                                                                        .withValues(
                                                                            alpha:
                                                                                0.12),
                                                                  CellIssueType
                                                                        .duplicate =>
                                                                    AppTheme
                                                                        .warning
                                                                        .withValues(
                                                                            alpha:
                                                                                0.16),
                                                                  null => isFormulaCell
                                                                      ? AppTheme
                                                                          .accent
                                                                          .withValues(
                                                                              alpha: 0.08)
                                                                      : null,
                                                                };
                                                                return InkWell(
                                                                  onTap: _isBusy
                                                                      ? null
                                                                      : () {
                                                                          final colHeader = c < _preview.headers.length &&
                                                                                  _preview.headers[c].trim().isNotEmpty
                                                                              ? _preview.headers[c].trim()
                                                                              : 'Col ${ExcelService.indexToColumnLetter(c)}';
                                                                          _editCellDialog(
                                                                            rowIndex:
                                                                                sheetRowIdx,
                                                                            colIndex:
                                                                                c,
                                                                            currentValue:
                                                                                rawEditableVal,
                                                                            title:
                                                                                'Edit $colHeader (Row ${r + 1})',
                                                                          );
                                                                        },
                                                                  child:
                                                                      Container(
                                                                    width:
                                                                        colWidths[
                                                                            c],
                                                                    height:
                                                                        rowHeights[
                                                                            r],
                                                                    alignment:
                                                                        Alignment
                                                                            .centerLeft,
                                                                    decoration:
                                                                        BoxDecoration(
                                                                      color:
                                                                          tintColor,
                                                                      border:
                                                                          Border(
                                                                        right: c <
                                                                                colCount -
                                                                                    1
                                                                            ? gridBorder
                                                                            : BorderSide
                                                                                .none,
                                                                      ),
                                                                    ),
                                                                    child:
                                                                        _ExcelCellBox(
                                                                      text: isFormulaCell &&
                                                                              displayVal !=
                                                                                  rawEditableVal
                                                                          ? 'fx $displayVal'
                                                                          : displayVal,
                                                                      fontFamilyOverride: previewSerif
                                                                          ? 'serif'
                                                                          : null,
                                                                      fontSizeOverride:
                                                                          dataFontPx,
                                                                    ),
                                                                  ),
                                                                );
                                                              }(),
                                                          ],
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: Material(
        color: scheme.surface,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
          ),
          padding: EdgeInsets.fromLTRB(
            AppTheme.s16,
            10,
            AppTheme.s16,
            MediaQuery.paddingOf(context).bottom + 12,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _isBusy ? null : _addRowDialog,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add Row'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isBusy
                          ? null
                          : () => _showExcelToolsDrawer(
                                isDriveLinked: isDriveLinked,
                                filteredRows: filtered.rows,
                                colCount: colCount,
                              ),
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: const Text('Tools & Style'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: FilledButton.icon(
                      onPressed: _isBusy
                          ? null
                          : () => _syncDrive(convertToGoogleSheet: true),
                      icon: const Icon(Icons.add_to_drive_rounded, size: 18),
                      label: const Text(
                        'Google Sheet',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: 'Share .xlsx',
                    onPressed: _isBusy ? null : _shareWorkbook,
                    icon: const Icon(Icons.share_outlined, size: 20),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: FilledButton.tonal(
                      onPressed: _isBusy ? null : () => Navigator.pop(context),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExcelCellBox extends StatelessWidget {
  final String text;
  final bool isHeader;
  final bool isRowNumber;
  final bool alignCenter;
  final Color? headerColorOverride;
  final String? fontFamilyOverride;
  final double? fontSizeOverride;

  const _ExcelCellBox({
    required this.text,
    this.isHeader = false,
    this.isRowNumber = false,
    this.alignCenter = false,
    this.headerColorOverride,
    this.fontFamilyOverride,
    this.fontSizeOverride,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Text(
        text.isEmpty ? ' ' : text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        textAlign: alignCenter ? TextAlign.center : TextAlign.start,
        style: TextStyle(
          fontFamily: fontFamilyOverride,
          fontSize: fontSizeOverride ?? (isHeader ? 12.5 : 13),
          fontWeight: isHeader
              ? FontWeight.w700
              : (isRowNumber ? FontWeight.w600 : FontWeight.w500),
          color: isHeader
              ? (headerColorOverride ?? scheme.primary)
              : (isRowNumber
                  ? scheme.onSurface.withValues(alpha: 0.5)
                  : scheme.onSurface),
        ),
      ),
    );
  }
}

class _EditCellSheet extends StatefulWidget {
  final String title;
  final String initialValue;

  const _EditCellSheet({
    required this.title,
    required this.initialValue,
  });

  @override
  State<_EditCellSheet> createState() => _EditCellSheetState();
}

class _EditCellSheetState extends State<_EditCellSheet> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppTheme.s16,
        AppTheme.s8,
        AppTheme.s16,
        MediaQuery.viewInsetsOf(context).bottom + AppTheme.s24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.edit_outlined, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            autofocus: true,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(labelText: 'Cell Value'),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(context, _ctrl.text),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Save Cell'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
