import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../data/services/table_detector_service.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../providers/app_providers.dart';
import '../widgets/sheet_access_dialog.dart';

/// Interactive Table Mode editor:
/// - Detected grid with draggable row & column divider lines
/// - Column-to-Excel mapping dropdowns
/// - Editable preview table with red low-confidence highlights
/// - Multi-page continuous row append & save all rows to Excel in one tap
class TableEditorScreen extends ConsumerStatefulWidget {
  final DetectedTableGrid? initialGrid;

  const TableEditorScreen({super.key, this.initialGrid});

  @override
  ConsumerState<TableEditorScreen> createState() => _TableEditorScreenState();
}

class _TableEditorScreenState extends ConsumerState<TableEditorScreen> {
  late DetectedTableGrid _grid;
  late Map<int, ColumnRule> _columnMapping;
  int _registerColIndex = 0;
  int _pagesScanned = 1;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _grid = widget.initialGrid ?? TableDetectorService.defaultSampleGrid();
    _columnMapping = {
      0: const ColumnRule(
        excelColumnLetter: 'A',
        headerName: 'Register No',
        valueType: ColumnValueType.registerNo,
      ),
      1: const ColumnRule(
        excelColumnLetter: 'B',
        headerName: 'Student Name',
        valueType: ColumnValueType.text,
      ),
      2: const ColumnRule(
        excelColumnLetter: 'C',
        headerName: 'External Mark',
        valueType: ColumnValueType.number,
        minNumeric: 0,
        maxNumeric: 100,
      ),
    };
  }

  void _addNextPageRows() {
    HapticFeedback.lightImpact();
    final nextPage = DetectedTableGrid(
      rowDividers: _grid.rowDividers,
      colDividers: _grid.colDividers,
      cells: [
        ['24CS010', 'Priya Dharshini', '89'],
        ['24CS011', 'Arjun Reddy', '76'],
      ],
      cellConfidences: [
        [0.97, 0.96, 0.94],
        [0.97, 0.95, 0.72],
      ],
    );
    setState(() {
      _grid = ref.read(tableDetectorServiceProvider).appendMultiPageRows(
            existing: _grid,
            nextPage: nextPage,
          );
      _pagesScanned++;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Page $_pagesScanned appended (${_grid.cells.length} rows total).'),
      ),
    );
  }

  Future<void> _saveTemplate() async {
    final nameCtrl = TextEditingController(
      text: 'Table Format (${_grid.colCount} cols)',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save Table Mapping Template'),
        content: TextField(
          controller: nameCtrl,
          decoration: const InputDecoration(labelText: 'Template Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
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
  }

  Future<void> _saveAllToExcel() async {
    setState(() => _isSaving = true);
    HapticFeedback.heavyImpact();
    final written =
        await ref.read(workspaceProvider.notifier).saveTableGridToExcel(
              grid: _grid,
              columnMapping: _columnMapping,
              registerColIndex: _registerColIndex,
            );
    if (!mounted) return;
    setState(() => _isSaving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.accent,
        content: Text('Saved $written rows into Excel sheet!'),
      ),
    );
    Navigator.of(context).pop();
  }

  Future<void> _editCell(int row, int col) async {
    final ctrl = TextEditingController(text: _grid.cells[row][col]);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit Row ${row + 1}, Col ${col + 1}'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Update'),
          ),
        ],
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
        title: Text('Table Editor • Page $_pagesScanned'),
        actions: [
          IconButton(
            tooltip: 'Sheet Access & Ownership',
            onPressed: () => showSheetAccessDialog(context, ref),
            icon: const Icon(Icons.admin_panel_settings_outlined),
          ),
          IconButton(
            tooltip: 'Save Table Template',
            onPressed: _saveTemplate,
            icon: const Icon(Icons.bookmark_add_outlined),
          ),
          IconButton(
            tooltip: 'Add Next Page',
            onPressed: canEdit ? _addNextPageRows : null,
            icon: const Icon(Icons.post_add_rounded),
          ),
        ],
      ),
      body: ListView(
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
          // 1. Draggable Row & Column Grid Overlay Preview
          Text(
            'Drag blue lines to adjust detected rows & columns',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppTheme.s8),
          SizedBox(
            height: 190,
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
                      // Draggable Horizontal Row Lines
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
                                divs[i] =
                                    ((divs[i] * h + d.delta.dy) / h).clamp(0.04, 0.96);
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
                      // Draggable Vertical Column Lines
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
                                divs[j] =
                                    ((divs[j] * w + d.delta.dx) / w).clamp(0.04, 0.96);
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

          // 2. Column-to-Excel Mapping
          Text(
            'Map Detected Columns to Excel',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: AppTheme.s8),
          SmartCard(
            child: Column(
              children: List.generate(_grid.colCount, (colIdx) {
                final rule = _columnMapping[colIdx] ??
                    ColumnRule(
                      excelColumnLetter: String.fromCharCode(65 + colIdx),
                      headerName: 'Col ${colIdx + 1}',
                      valueType: ColumnValueType.text,
                    );
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 64,
                        child: Text(
                          'Col ${colIdx + 1}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: rule.excelColumnLetter,
                          isDense: true,
                          items: const ['A', 'B', 'C', 'D', 'E', 'F']
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c,
                                  child: Text('Excel Col $c'),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val == null) return;
                            setState(() {
                              _columnMapping[colIdx] = ColumnRule(
                                excelColumnLetter: val,
                                headerName: rule.headerName,
                                valueType: rule.valueType,
                              );
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<ColumnValueType>(
                          initialValue: rule.valueType,
                          isDense: true,
                          items: ColumnValueType.values
                              .map(
                                (t) => DropdownMenuItem(
                                  value: t,
                                  child: Text(
                                    t.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (t) {
                            if (t == null) return;
                            setState(() {
                              if (t == ColumnValueType.registerNo) {
                                _registerColIndex = colIdx;
                              }
                              _columnMapping[colIdx] = ColumnRule(
                                excelColumnLetter: rule.excelColumnLetter,
                                headerName: rule.headerName,
                                valueType: t,
                              );
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // 3. Editable Preview Table (Red = Low Confidence)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Editable OCR Preview (${_grid.cells.length} rows)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const StatusPill(
                label: 'Red = Low Confidence',
                color: AppTheme.danger,
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          SmartCard(
            padding: const EdgeInsets.all(8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 18,
                columns: List.generate(
                  _grid.colCount,
                  (c) => DataColumn(
                    label: Text(
                      'Col ${c + 1} (${_columnMapping[c]?.excelColumnLetter ?? ''})',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                rows: List.generate(_grid.cells.length, (r) {
                  return DataRow(
                    cells: List.generate(_grid.colCount, (c) {
                      final val = c < _grid.cells[r].length ? _grid.cells[r][c] : '';
                      final conf = (r < _grid.cellConfidences.length &&
                              c < _grid.cellConfidences[r].length)
                          ? _grid.cellConfidences[r][c]
                          : 0.95;
                      final isLow = conf < 0.78;
                      return DataCell(
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: isLow
                              ? BoxDecoration(
                                  color: AppTheme.danger.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AppTheme.danger),
                                )
                              : null,
                          child: Text(
                            val,
                            style: TextStyle(
                              color: isLow ? AppTheme.danger : null,
                              fontWeight: isLow ? FontWeight.w700 : null,
                            ),
                          ),
                        ),
                        onTap: canEdit ? () => _editCell(r, c) : null,
                      );
                    }),
                  );
                }),
              ),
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
                  ? 'Save All ${_grid.cells.length} Rows to Excel'
                  : 'Locked (${policy?.accessMode.label ?? 'View Only'})',
            ),
          ),
        ],
      ),
    );
  }
}
