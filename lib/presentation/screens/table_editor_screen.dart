import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/table_detector_service.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../providers/app_providers.dart';
import '../widgets/sheet_access_dialog.dart';

/// Interactive Table Mode editor:
/// - Draggable row & column divider lines
/// - Universal column-to-Excel mapping
/// - Editable preview table with low-confidence highlights
/// - Multi-page append & batch convert to Excel / Google Sheets
class TableEditorScreen extends ConsumerStatefulWidget {
  final DetectedTableGrid? initialGrid;

  const TableEditorScreen({super.key, this.initialGrid});

  @override
  ConsumerState<TableEditorScreen> createState() => _TableEditorScreenState();
}

class _TableEditorScreenState extends ConsumerState<TableEditorScreen> {
  late DetectedTableGrid _grid;
  late Map<int, ColumnRule> _columnMapping;
  int? _keyColIndex;
  bool _matchExistingByKey = false;
  int _pagesScanned = 1;
  bool _isSaving = false;
  bool _showGridDividers = false;

  @override
  void initState() {
    super.initState();
    _grid = widget.initialGrid ?? TableDetectorService.defaultSampleGrid();
    final ws = ref.read(workspaceProvider);
    final preview = ws.excelPreview;
    final inferredTypes = TableDetectorService.inferColumnTypes(_grid);
    final colCount = math.max(1, _grid.colCount);

    _columnMapping = {};
    for (var c = 0; c < colCount; c++) {
      final type = c < inferredTypes.length ? inferredTypes[c] : ColumnValueType.text;
      if (type == ColumnValueType.idCode && _keyColIndex == null) {
        _keyColIndex = c;
      }
      final header = c < _grid.detectedHeaders.length &&
              _grid.detectedHeaders[c].trim().isNotEmpty
          ? _grid.detectedHeaders[c].trim()
          : ((preview != null &&
                  c < preview.headers.length &&
                  preview.headers[c].trim().isNotEmpty)
              ? preview.headers[c].trim()
              : 'Column ${ExcelService.indexToColumnLetter(c)}');

      _columnMapping[c] = ColumnRule(
        excelColumnLetter: ExcelService.indexToColumnLetter(c),
        headerName: header,
        valueType: type,
      );
    }
  }

  Future<void> _addNextPageRows() async {
    HapticFeedback.lightImpact();
    final choice = await showMobileBottomSheet<String>(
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
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Scan Next Page (Camera)'),
              subtitle: const Text('Capture and append detected rows'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Import Next Page (Gallery)'),
              subtitle: const Text('Pick page photo and append rows'),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.post_add_rounded),
              title: const Text('Add Blank Row'),
              onTap: () => Navigator.pop(ctx, 'blank'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;

    if (choice == 'blank') {
      final cols = _grid.colCount <= 0 ? 3 : _grid.colCount;
      final nextPage = DetectedTableGrid(
        rowDividers: _grid.rowDividers,
        colDividers: _grid.colDividers,
        cells: [List<String>.filled(cols, '')],
        cellConfidences: [List<double>.filled(cols, 1.0)],
      );
      setState(() {
        _grid = ref.read(tableDetectorServiceProvider).appendMultiPageRows(
              existing: _grid,
              nextPage: nextPage,
            );
      });
      return;
    }

    try {
      final picked = await ImagePicker().pickImage(
        source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
        imageQuality: 95,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      final processed = await ref.read(imageProcessingServiceProvider).processForOcr(
            sourceBytes: bytes,
            selectedArea: const NormalizedRect(left: 0.02, top: 0.02, width: 0.96, height: 0.96),
            autoFixLowLight: true,
          );
      final ocrEls = await ref
          .read(ocrServiceProvider)
          .recognizeTableElementsFromBytes(processed.bestOcrBytes);
      final nextGrid = await ref.read(tableDetectorServiceProvider).detectTableGridWithOcr(
            processed.bestOcrBytes,
            ocrElements: ocrEls,
          );
      if (!mounted) return;
      setState(() {
        _grid = ref.read(tableDetectorServiceProvider).appendMultiPageRows(
              existing: _grid,
              nextPage: nextGrid,
            );
        _pagesScanned++;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text('Appended page $_pagesScanned (${_grid.cells.length} total rows).'),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not scan next page: $e')),
        );
      }
    }
  }

  Future<void> _saveTemplate() async {
    final nameCtrl = TextEditingController(
      text: 'Table Format (${_grid.colCount} cols)',
    );
    try {
      final name = await showMobileBottomSheet<String>(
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
                'Save Table Mapping Template',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Template Name'),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
                      child: const Text('Save'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      if (name != null && name.isNotEmpty) {
        await ref
            .read(workspaceProvider.notifier)
            .saveTableTemplate(name, _columnMapping);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Saved table template "$name"')),
          );
        }
      }
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _saveAllToExcel() async {
    final hasData = _grid.cells.any((r) => r.any((c) => c.trim().isNotEmpty));
    if (!hasData) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.warning,
          content: Text('No table values to save. Tap any cell to enter or rescan.'),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    HapticFeedback.heavyImpact();
    try {
      final written =
          await ref.read(workspaceProvider.notifier).saveTableGridToExcel(
                grid: _grid,
                columnMapping: _columnMapping,
                keyColIndex: _keyColIndex,
                matchExistingByKey: _matchExistingByKey,
              );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text('Saved $written rows into sheet!'),
        ),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Failed to save to sheet: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _editCell(int row, int col) async {
    final ctrl = TextEditingController(text: _grid.cells[row][col]);
    try {
      final updated = await showMobileBottomSheet<String>(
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
                'Edit Row ${row + 1}, Col ${col + 1}',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Cell Value'),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                      child: const Text('Update'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      if (updated != null) {
        setState(() {
          final newCells = _grid.cells.map((r) => [...r]).toList();
          final newConf = _grid.cellConfidences.map((r) => [...r]).toList();
          newCells[row][col] = updated;
          newConf[row][col] = 1.0;
          _grid = _grid.copyWith(cells: newCells, cellConfidences: newConf);
        });
      }
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _showTableColumnActions(int colIndex) async {
    final curHeader = _columnMapping[colIndex]?.headerName ?? 'Col ${colIndex + 1}';
    final canDelete = _grid.colCount > 1;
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
              'Column: $curHeader',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.edit_outlined, color: AppTheme.primary),
              title: const Text('Rename Header'),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.add_box_outlined, color: AppTheme.accent),
              title: const Text('Add Column'),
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
                style: TextStyle(color: canDelete ? AppTheme.danger : null),
              ),
              subtitle: Text(
                canDelete
                    ? 'Remove this column before saving'
                    : 'Keep at least one column',
              ),
              onTap: canDelete ? () => Navigator.pop(ctx, 'delete') : null,
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'rename') {
      final ctrl = TextEditingController(text: curHeader);
      try {
        final nextName = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Rename Column'),
            content: TextField(controller: ctrl, autofocus: true),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                child: const Text('Save'),
              ),
            ],
          ),
        );
        if (nextName != null && nextName.isNotEmpty && mounted) {
          setState(() {
            final rule = _columnMapping[colIndex];
            if (rule != null) {
              _columnMapping[colIndex] = rule.copyWith(headerName: nextName);
            }
          });
        }
      } finally {
        ctrl.dispose();
      }
    } else if (action == 'add') {
      final newIdx = _grid.colCount;
      setState(() {
        final newCells = _grid.cells.map((r) => [...r, '']).toList();
        final newConfs = _grid.cellConfidences.map((r) => [...r, 1.0]).toList();
        final newDivs = [
          ..._grid.colDividers,
          1.0,
        ];
        final newHeaders = [
          ..._grid.detectedHeaders,
          'Col ${newIdx + 1}',
        ];
        _grid = _grid.copyWith(
          cells: newCells,
          cellConfidences: newConfs,
          colDividers: newDivs,
          detectedHeaders: newHeaders,
        );
        _columnMapping[newIdx] = ColumnRule(
          excelColumnLetter: ExcelService.indexToColumnLetter(newIdx),
          headerName: 'Col ${newIdx + 1}',
          valueType: ColumnValueType.text,
        );
      });
    } else if (action == 'delete' && canDelete) {
      setState(() {
        final newCells = <List<String>>[];
        for (final r in _grid.cells) {
          final copy = List<String>.from(r);
          if (colIndex < copy.length) copy.removeAt(colIndex);
          newCells.add(copy);
        }
        final newConfs = <List<double>>[];
        for (final r in _grid.cellConfidences) {
          final copy = List<double>.from(r);
          if (colIndex < copy.length) copy.removeAt(colIndex);
          newConfs.add(copy);
        }
        final newDivs = List<double>.from(_grid.colDividers);
        if (newDivs.length > 2) {
          newDivs.removeAt((colIndex + 1).clamp(1, newDivs.length - 1));
        }
        final remainingRules = <ColumnRule>[];
        for (var c = 0; c < _grid.colCount; c++) {
          if (c == colIndex) continue;
          final existing = _columnMapping[c];
          if (existing != null) remainingRules.add(existing);
        }
        final newHeaders = [
          for (var i = 0; i < remainingRules.length; i++)
            remainingRules[i].headerName,
        ];
        _grid = _grid.copyWith(
          cells: newCells,
          cellConfidences: newConfs,
          colDividers: newDivs,
          detectedHeaders: newHeaders,
        );
        _columnMapping = {
          for (var i = 0; i < remainingRules.length; i++)
            i: remainingRules[i].copyWith(
              excelColumnLetter: ExcelService.indexToColumnLetter(i),
            ),
        };
        if (_keyColIndex == colIndex) {
          _keyColIndex = null;
        } else if (_keyColIndex != null && _keyColIndex! > colIndex) {
          _keyColIndex = _keyColIndex! - 1;
        }
      });
    }
  }

  void _deleteGridRow(int rowIndex) {
    if (_grid.cells.length <= 1) return;
    setState(() {
      final newCells = List<List<String>>.from(_grid.cells)..removeAt(rowIndex);
      final newConfs = List<List<double>>.from(_grid.cellConfidences);
      if (rowIndex < newConfs.length) newConfs.removeAt(rowIndex);
      _grid = _grid.copyWith(cells: newCells, cellConfidences: newConfs);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ws = ref.watch(workspaceProvider);
    final user = ref.watch(authProvider).user;
    final policy = ws.activeSheetPolicy;
    final canEdit = policy?.canEdit(user) ?? true;

    return Scaffold(
      appBar: AppBar(
        title: Text('Edit Sheet • ${_grid.cells.length} rows'),
        actions: [
          IconButton(
            tooltip: 'Adjust Grid Lines',
            onPressed: () =>
                setState(() => _showGridDividers = !_showGridDividers),
            icon: Icon(
              _showGridDividers ? Icons.grid_off_rounded : Icons.grid_on_rounded,
            ),
          ),
          IconButton(
            tooltip: 'Add Blank Row',
            onPressed: canEdit ? _addNextPageRows : null,
            icon: const Icon(Icons.post_add_rounded),
          ),
          IconButton(
            tooltip: 'More Options',
            icon: const Icon(Icons.more_horiz_rounded),
            onPressed: () async {
              final val = await showMobileBottomSheet<String>(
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
                        'Table Options',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                      const SizedBox(height: AppTheme.s8),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.bookmark_add_outlined),
                        title: const Text('Save Table Template'),
                        onTap: () => Navigator.pop(ctx, 'template'),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.admin_panel_settings_outlined),
                        title: const Text('Sheet Access & Ownership'),
                        onTap: () => Navigator.pop(ctx, 'access'),
                      ),
                    ],
                  ),
                ),
              );
              if (!mounted || val == null) return;
              if (val == 'template') await _saveTemplate();
              if (!context.mounted) return;
              if (val == 'access') showSheetAccessDialog(context, ref);
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          if (!canEdit && policy != null) ...[
            StatusPill(
              label: policy.editDeniedReason(user),
              color: policy.accessMode == SheetAccessMode.viewOnly
                  ? AppTheme.warning
                  : AppTheme.danger,
              icon: Icons.lock_outline_rounded,
            ),
            const SizedBox(height: AppTheme.s16),
          ],
          if (_showGridDividers) ...[
            Text(
              'Drag blue/green lines to adjust detected rows & columns',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppTheme.s8),
            SizedBox(
              height: 170,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final h = constraints.maxHeight;
                  return Container(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Stack(
                      children: [
                        for (var i = 0; i < _grid.rowDividers.length; i++)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: (_grid.rowDividers[i] * h - 10).clamp(0, h - 20),
                            height: 20,
                            child: GestureDetector(
                              onVerticalDragUpdate: (d) {
                                setState(() {
                                  final divs = [..._grid.rowDividers];
                                  divs[i] = ((divs[i] * h + d.delta.dy) / h)
                                      .clamp(0.04, 0.96);
                                  divs.sort();
                                  _grid = _grid.copyWith(rowDividers: divs);
                                });
                              },
                              child: Center(
                                child: Container(
                                  height: 2.5,
                                  color: AppTheme.primary.withValues(alpha: 0.75),
                                ),
                              ),
                            ),
                          ),
                        for (var j = 0; j < _grid.colDividers.length; j++)
                          Positioned(
                            top: 0,
                            bottom: 0,
                            left: (_grid.colDividers[j] * w - 10).clamp(0, w - 20),
                            width: 20,
                            child: GestureDetector(
                              onHorizontalDragUpdate: (d) {
                                setState(() {
                                  final divs = [..._grid.colDividers];
                                  divs[j] = ((divs[j] * w + d.delta.dx) / w)
                                      .clamp(0.04, 0.96);
                                  divs.sort();
                                  _grid = _grid.copyWith(colDividers: divs);
                                });
                              },
                              child: Center(
                                child: Container(
                                  width: 2.5,
                                  color: AppTheme.accent.withValues(alpha: 0.85),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: AppTheme.s16),
          ],

          // Mobile Spreadsheet Table (front and center!)
          Row(
            children: [
              Expanded(
                child: Text(
                  'Tap cell, header, or # row to edit / delete',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              Text(
                'Page $_pagesScanned',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          Container(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: scheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                border: TableBorder.symmetric(
                  inside: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.65),
                    width: 0.8,
                  ),
                ),
                children: [
                  TableRow(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.08),
                    ),
                    children: [
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        child: Text(
                          '#',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                        ),
                      ),
                      for (var c = 0; c < _grid.colCount; c++)
                        InkWell(
                          onTap: canEdit ? () => _showTableColumnActions(c) : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Text(
                              '${_columnMapping[c]?.excelColumnLetter ?? ''} • ${_columnMapping[c]?.headerName ?? 'Col ${c + 1}'}',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  for (var r = 0; r < _grid.cells.length; r++)
                    TableRow(
                      decoration: BoxDecoration(
                        color: r.isOdd
                            ? scheme.surfaceContainerHighest.withValues(alpha: 0.25)
                            : scheme.surface,
                      ),
                      children: [
                        InkWell(
                          onTap: canEdit && _grid.cells.length > 1
                              ? () => _deleteGridRow(r)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 11,
                            ),
                            child: Text(
                              '${r + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scheme.onSurface.withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                        ),
                        for (var c = 0; c < _grid.colCount; c++)
                          Builder(
                            builder: (_) {
                              final val = c < _grid.cells[r].length
                                  ? _grid.cells[r][c]
                                  : '';
                              final conf = (r < _grid.cellConfidences.length &&
                                      c < _grid.cellConfidences[r].length)
                                  ? _grid.cellConfidences[r][c]
                                  : 0.95;
                              final isLow = conf < 0.78;
                              return InkWell(
                                onTap: canEdit ? () => _editCell(r, c) : null,
                                child: Container(
                                  constraints: const BoxConstraints(minWidth: 96),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 11,
                                  ),
                                  color: isLow
                                      ? AppTheme.danger.withValues(alpha: 0.12)
                                      : null,
                                  child: Text(
                                    val.isEmpty ? '—' : val,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: isLow
                                          ? AppTheme.danger
                                          : (val.isEmpty
                                              ? scheme.onSurface.withValues(alpha: 0.35)
                                              : scheme.onSurface),
                                      fontWeight:
                                          isLow ? FontWeight.w700 : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Collapsible Column Mapping
          SmartCard(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: 4),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text(
                'Column Mapping',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
              ),
              subtitle: Text(
                '${_grid.colCount} columns mapped to Excel',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              children: [
                const SizedBox(height: 6),
                for (var colIdx = 0; colIdx < _grid.colCount; colIdx++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: LayoutBuilder(
                      builder: (context, rowBox) {
                        final rule = _columnMapping[colIdx] ??
                            ColumnRule(
                              excelColumnLetter:
                                  ExcelService.indexToColumnLetter(colIdx),
                              headerName: 'Col ${colIdx + 1}',
                              valueType: ColumnValueType.text,
                            );
                        final excelDropdown = MobilePickerField(
                          label: 'Sheet Col',
                          valueText: 'Col ${rule.excelColumnLetter}',
                          onTap: () async {
                            final val = await showMobilePickerSheet<String>(
                              context: context,
                              title: 'Col ${colIdx + 1} → Sheet Column',
                              headerIcon: Icons.view_column_outlined,
                              selectedValue: rule.excelColumnLetter,
                              options: List.generate(
                                math.max(26, ws.excelPreview?.headers.length ?? 26),
                                (idx) {
                                  final c = ExcelService.indexToColumnLetter(idx);
                                  final h = (ws.excelPreview != null &&
                                          idx < ws.excelPreview!.headers.length)
                                      ? ws.excelPreview!.headers[idx].trim()
                                      : '';
                                  return MobilePickerOption<String>(
                                    value: c,
                                    label: h.isEmpty ? 'Column $c' : 'Col $c • $h',
                                  );
                                },
                              ),
                            );
                            if (val == null || !mounted) return;
                            setState(() {
                              _columnMapping[colIdx] = rule.copyWith(
                                excelColumnLetter: val,
                              );
                            });
                          },
                        );

                        final typeDropdown = MobilePickerField(
                          label: 'Type',
                          valueText: rule.valueType.label,
                          onTap: () async {
                            final t = await showMobilePickerSheet<ColumnValueType>(
                              context: context,
                              title: 'Col ${colIdx + 1} Value Type',
                              headerIcon: Icons.tune_rounded,
                              selectedValue: rule.valueType,
                              options: ColumnValueType.values
                                  .map(
                                    (vt) => MobilePickerOption<ColumnValueType>(
                                      value: vt,
                                      label: vt.label,
                                    ),
                                  )
                                  .toList(),
                            );
                            if (t == null || !mounted) return;
                            setState(() {
                              if (t == ColumnValueType.idCode) {
                                _keyColIndex = colIdx;
                              }
                              _columnMapping[colIdx] = rule.copyWith(valueType: t);
                            });
                          },
                        );

                        if (rowBox.maxWidth < 340) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                rule.headerName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(child: excelDropdown),
                                  const SizedBox(width: 8),
                                  Expanded(child: typeDropdown),
                                ],
                              ),
                            ],
                          );
                        }

                        return Row(
                          children: [
                            SizedBox(
                              width: 56,
                              child: Text(
                                'Col ${colIdx + 1}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Expanded(child: excelDropdown),
                            const SizedBox(width: 8),
                            Expanded(child: typeDropdown),
                          ],
                        );
                      },
                    ),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Update existing row by ID'),
                  value: _matchExistingByKey,
                  onChanged: (v) => setState(() => _matchExistingByKey = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s24),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: canEdit ? AppTheme.accent : AppTheme.warning,
            ),
            onPressed: (!canEdit || _isSaving) ? null : _saveAllToExcel,
            icon: Icon(
              canEdit ? Icons.save_alt_rounded : Icons.lock_outline_rounded,
            ),
            label: Text(
              canEdit
                  ? 'Save ${_grid.cells.length} Rows to Sheet'
                  : 'Locked (${policy?.accessMode.label ?? 'View Only'})',
            ),
          ),
        ],
        ),
      ),
    );
  }
}
