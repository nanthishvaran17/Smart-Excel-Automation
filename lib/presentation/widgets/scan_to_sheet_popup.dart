import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../../data/services/ocr_service.dart';
import '../../data/services/table_detector_service.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../providers/app_providers.dart';
import '../screens/table_editor_screen.dart';
import 'excel_preview_sheet.dart';
import 'google_drive_picker_sheet.dart';

/// Popup shown after any scan so the user can pick the destination Excel/Google
/// Sheet, Worksheet Tab, and Target Columns (or create a new sheet) and
/// convert the scanned content directly with minimal manual typing.
Future<bool?> showScanToSheetPopup(
  BuildContext context, {
  OcrRecognitionResult? ocrResult,
  DetectedTableGrid? tableGrid,
  Uint8List? proofBytes,
}) {
  return showMobileBottomSheet<bool>(
    context: context,
    isDismissible: true,
    builder: (_) => ScanToSheetPopup(
      ocrResult: ocrResult,
      tableGrid: tableGrid,
      proofBytes: proofBytes,
    ),
  );
}

class ScanToSheetPopup extends ConsumerStatefulWidget {
  final OcrRecognitionResult? ocrResult;
  final DetectedTableGrid? tableGrid;
  final Uint8List? proofBytes;

  const ScanToSheetPopup({
    super.key,
    this.ocrResult,
    this.tableGrid,
    this.proofBytes,
  });

  @override
  ConsumerState<ScanToSheetPopup> createState() => _ScanToSheetPopupState();
}

class _ScanToSheetPopupState extends ConsumerState<ScanToSheetPopup> {
  late String _selectedSheetName;
  late String _targetColumn;
  late ColumnValueType _valueType;
  late TextEditingController _keyCtrl;
  late TextEditingController _labelCtrl;
  late TextEditingController _valueCtrl;

  // For table scans: detected col index -> target Excel column letter
  late Map<int, String> _tableColLetters;
  late Set<int> _includedTableCols;
  final Set<int> _customColOverrides = {};
  late Set<int> _includedTableRows;

  // For form/text/card scans with multiple detected fields (e.g. Name, Reg, Mark)
  late List<({String label, String value, ColumnValueType type})> _detectedFields;
  late Set<int> _selectedFieldIndices;
  late Map<int, String> _fieldColLetters;
  final Set<int> _customFieldColOverrides = {};

  bool _matchByKey = false;
  bool _rememberForNextScans = false;
  bool _isSaving = false;
  bool _convertedToExcel = false;
  bool _isConvertingDrive = false;
  bool _convertedToGoogleSheet = false;
  String? _driveError;
  int _savedRowCount = 0;

  // For creating a new sheet inline
  bool _creatingNewSheet = false;
  late TextEditingController _newSheetTitleCtrl;
  late TextEditingController _newTabNameCtrl;
  late TextEditingController _newHeadersCtrl;

  bool get _isTableScan =>
      widget.tableGrid != null && widget.tableGrid!.cells.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final ws = ref.read(workspaceProvider);
    final preview = ws.excelPreview;
    final session = ws.activeSession;
    final settings = ref.read(appSettingsProvider);

    _selectedSheetName = preview?.activeSheet ?? session?.sheetName ?? 'Sheet1';
    _targetColumn = session?.targetColumn ??
        preview?.suggestedTargetColumnLetter ??
        'C';
    _valueType = session?.valueType ?? ColumnValueType.text;
    _rememberForNextScans = settings.skipPopupQuickConvert;

    final ocr = widget.ocrResult;
    _keyCtrl = TextEditingController(text: ocr?.detectedKey ?? '');
    _labelCtrl = TextEditingController(
      text: ocr?.detectedLabel ??
          (ocr != null && ocr.extractedLines.length > 1
              ? ocr.extractedLines.first
              : ''),
    );
    _valueCtrl = TextEditingController(text: ocr?.filteredValue ?? '');

    final colCount = _isTableScan ? widget.tableGrid!.colCount : 0;
    _tableColLetters = {
      for (var c = 0; c < colCount; c++)
        c: ExcelService.indexToColumnLetter(c),
    };
    _includedTableCols = {for (var c = 0; c < colCount; c++) c};
    _includedTableRows = _isTableScan
        ? {for (var r = 0; r < widget.tableGrid!.cells.length; r++) r}
        : <int>{};

    _detectedFields = _isTableScan ? const [] : _extractSelectableFields(ocr);
    _selectedFieldIndices = {
      for (var i = 0; i < _detectedFields.length; i++) i,
    };
    _fieldColLetters = {
      for (var i = 0; i < _detectedFields.length; i++)
        i: ExcelService.indexToColumnLetter(i),
    };

    final suggestedHeaders = _computeSuggestedHeaders();

    _newSheetTitleCtrl = TextEditingController(
      text: ExcelService.defaultSheetBaseName(),
    );
    _newTabNameCtrl = TextEditingController(text: 'Sheet1');
    _newHeadersCtrl = TextEditingController(text: suggestedHeaders);
  }

  ColumnValueType _inferFieldType(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty && double.tryParse(trimmed) != null) {
      return ColumnValueType.number;
    }
    return ColumnValueType.text;
  }

  List<({String label, String value, ColumnValueType type})>
      _extractSelectableFields(OcrRecognitionResult? ocr) {
    if (ocr == null) return const [];
    if (ocr.extractedKeyValues.isNotEmpty) {
      return ocr.extractedKeyValues.entries
          .map(
            (e) => (
              label: e.key.trim(),
              value: e.value.trim(),
              type: _inferFieldType(e.value),
            ),
          )
          .where((e) => e.label.isNotEmpty && e.value.isNotEmpty)
          .toList();
    }
    if (ocr.extractedLines.length >= 2) {
      final structured = TableDetectorService.buildStructuredGridFromOcrResult(ocr);
      final list = <({String label, String value, ColumnValueType type})>[];
      for (var i = 0; i < structured.cells.length; i++) {
        final row = structured.cells[i];
        final left = row.isNotEmpty ? row[0].trim() : '';
        final right = row.length > 1 ? row[1].trim() : '';
        if (left.isEmpty && right.isEmpty) continue;
        if (right.isNotEmpty) {
          list.add((label: left, value: right, type: _inferFieldType(right)));
        } else {
          list.add((label: 'Field ${list.length + 1}', value: left, type: _inferFieldType(left)));
        }
      }
      return list;
    }
    return const [];
  }

  String _computeSuggestedHeaders() {
    if (_isTableScan) {
      final sorted = _includedTableCols.toList()..sort();
      final headers = sorted
          .map((c) => c < widget.tableGrid!.detectedHeaders.length
              ? widget.tableGrid!.detectedHeaders[c]
              : 'Col ${c + 1}')
          .where((h) => h.trim().isNotEmpty)
          .toList();
      if (headers.isNotEmpty) return headers.join(', ');
    }
    if (_detectedFields.isNotEmpty && _selectedFieldIndices.isNotEmpty) {
      final sorted = _selectedFieldIndices.toList()..sort();
      return sorted.map((i) => _detectedFields[i].label).join(', ');
    }
    return _ocrKeyHeadersFallback() ?? 'ID / Key, Item / Name, Value, Notes';
  }

  /// Packs all selected non-overridden indices sequentially into `Col A, Col B...`
  /// so deselecting unwanted fields never leaves blank gap columns in Excel.
  void _repackSequentialLetters(
    Set<int> selectedIndices,
    Map<int, String> colLetters,
    Set<int> pinnedOverrides,
  ) {
    final sorted = selectedIndices.toList()..sort();
    final usedPinnedLetters = <String>{
      for (final idx in sorted)
        if (pinnedOverrides.contains(idx) && colLetters[idx] != null)
          colLetters[idx]!,
    };
    var nextCol = 0;
    for (final idx in sorted) {
      if (pinnedOverrides.contains(idx)) continue;
      var candidate = ExcelService.indexToColumnLetter(nextCol);
      while (usedPinnedLetters.contains(candidate)) {
        nextCol++;
        candidate = ExcelService.indexToColumnLetter(nextCol);
      }
      colLetters[idx] = candidate;
      nextCol++;
    }
    _newHeadersCtrl.text = _computeSuggestedHeaders();
  }

  Future<String?> _pickExcelColumnLetter({
    required String fieldLabel,
    required String currentLetter,
    required int availableColCount,
    required ExcelWorkbookPreview? preview,
  }) {
    return showMobilePickerSheet<String>(
      context: context,
      title: 'Map "$fieldLabel" to Excel Column',
      headerIcon: Icons.view_column_outlined,
      selectedValue: currentLetter,
      options: List.generate(availableColCount, (i) {
        final ltr = ExcelService.indexToColumnLetter(i);
        final h = (preview != null &&
                i < preview.headers.length &&
                preview.headers[i].trim().isNotEmpty)
            ? ' (${preview.headers[i].trim()})'
            : '';
        return MobilePickerOption<String>(
          value: ltr,
          label: 'Col $ltr$h',
        );
      }),
    );
  }

  String? _ocrKeyHeadersFallback() {
    final kv = widget.ocrResult?.extractedKeyValues;
    if (kv == null || kv.isEmpty) return null;
    return kv.keys.take(6).join(', ');
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _labelCtrl.dispose();
    _valueCtrl.dispose();
    _newSheetTitleCtrl.dispose();
    _newTabNameCtrl.dispose();
    _newHeadersCtrl.dispose();
    super.dispose();
  }

  Future<void> _switchTab(String tab) async {
    final path = ref.read(workspaceProvider).excelPreview?.filePath;
    setState(() => _selectedSheetName = tab);
    if (path != null) {
      await ref
          .read(workspaceProvider.notifier)
          .loadWorkbookFromPath(path, preferredSheet: tab);
    }
  }

  Future<void> _addNewTabDialog() async {
    final ctrl = TextEditingController(text: 'Scan_${DateTime.now().day}');
    final tabName = await showMobileBottomSheet<String>(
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
                const Icon(Icons.tab_outlined, color: AppTheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'New Worksheet Tab',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Tab Name'),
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
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add Tab'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (tabName != null && tabName.isNotEmpty) {
      final headers = _isTableScan && widget.tableGrid!.detectedHeaders.isNotEmpty
          ? widget.tableGrid!.detectedHeaders
          : const <String>[];
      final preview = await ref
          .read(workspaceProvider.notifier)
          .addSheetTabAndSelect(tabName: tabName, headers: headers);
      if (mounted) {
        setState(() => _selectedSheetName = preview.activeSheet);
      }
    }
  }

  Future<void> _createNewSheetAndSelect() async {
    final title = _newSheetTitleCtrl.text.trim();
    if (title.isEmpty) return;
    setState(() => _isSaving = true);
    try {
      final headers = _newHeadersCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final preview = await ref
          .read(workspaceProvider.notifier)
          .createNewSheetWorkbook(
            title: title,
            sheetName: _newTabNameCtrl.text.trim().isEmpty
                ? 'Sheet1'
                : _newTabNameCtrl.text.trim(),
            headers: headers,
          );
      if (!mounted) return;
      setState(() {
        _creatingNewSheet = false;
        _selectedSheetName = preview.activeSheet;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not create sheet: $e'),
        ),
      );
    }
  }

  Future<void> _convertAndSave() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    HapticFeedback.heavyImpact();

    try {
      ref
          .read(appSettingsProvider.notifier)
          .setSkipPopupQuickConvert(_rememberForNextScans);

      final notifier = ref.read(workspaceProvider.notifier);

      if (_isTableScan) {
        final rawGrid = widget.tableGrid!;
        final sortedRows = _includedTableRows.toList()..sort();
        final filteredCells = [
          for (final r in sortedRows)
            if (r < rawGrid.cells.length) rawGrid.cells[r],
        ];
        final filteredConfs = [
          for (final r in sortedRows)
            if (r < rawGrid.cellConfidences.length) rawGrid.cellConfidences[r],
        ];
        if (filteredCells.isEmpty || _includedTableCols.isEmpty) {
          setState(() => _isSaving = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: AppTheme.warning,
              content: Text('Select at least one column and row to save.'),
            ),
          );
          return;
        }
        final grid = rawGrid.copyWith(
          cells: filteredCells,
          cellConfidences: filteredConfs,
        );
        final colTypes = TableDetectorService.inferColumnTypes(grid);
        final mapping = <int, ColumnRule>{};
        final sortedCols = _includedTableCols.toList()..sort();
        for (final colIdx in sortedCols) {
          final letter = _tableColLetters[colIdx] ??
              ExcelService.indexToColumnLetter(colIdx);
          final header = colIdx < grid.detectedHeaders.length
              ? grid.detectedHeaders[colIdx]
              : 'Column $letter';
          final type =
              colIdx < colTypes.length ? colTypes[colIdx] : ColumnValueType.text;
          mapping[colIdx] = ColumnRule(
            excelColumnLetter: letter,
            headerName: header,
            valueType: type,
          );
        }

        final written = await notifier.saveTableGridToExcel(
          grid: grid,
          columnMapping: mapping,
          keyColIndex: _matchByKey && sortedCols.isNotEmpty ? sortedCols.first : null,
          matchExistingByKey: _matchByKey,
          overrideSheetName: _selectedSheetName,
        );

        if (!mounted) return;
        setState(() {
          _isSaving = false;
          _convertedToExcel = true;
          _savedRowCount = written;
        });
        return;
      }

      // Single / Form / Key-Value conversion
      final ws = ref.read(workspaceProvider);
      final preview = ws.excelPreview;
      final keyCol = preview?.keyColumnLetter ?? 'A';
      final labelCol = preview?.labelColumnLetter ?? 'B';

      final multiValues = <String, String>{};
      final multiHeaders = <String, String>{};
      final multiTypes = <String, ColumnValueType>{};
      if (_detectedFields.length >= 2 && !_matchByKey) {
        final sortedSelected = _selectedFieldIndices.toList()..sort();
        for (var i = 0; i < sortedSelected.length; i++) {
          final idx = sortedSelected[i];
          final field = _detectedFields[idx];
          final letter =
              _fieldColLetters[idx] ?? ExcelService.indexToColumnLetter(i);
          multiValues[letter] = field.value;
          multiHeaders[letter] = field.label;
          multiTypes[letter] = field.type;
        }
      } else {
        if (_keyCtrl.text.trim().isNotEmpty && _targetColumn != keyCol) {
          multiValues[keyCol] = _keyCtrl.text.trim();
        }
        if (_labelCtrl.text.trim().isNotEmpty &&
            _targetColumn != labelCol &&
            labelCol != keyCol) {
          multiValues[labelCol] = _labelCtrl.text.trim();
        }
        multiValues[_targetColumn] = _valueCtrl.text.trim();
      }

      final mainVal = multiValues.isNotEmpty && _detectedFields.length >= 2 && !_matchByKey
          ? multiValues.values.join(' | ')
          : (_valueCtrl.text.trim().isNotEmpty
              ? _valueCtrl.text.trim()
              : (multiValues.values.isNotEmpty ? multiValues.values.last : ''));

      if (mainVal.isEmpty && multiValues.values.every((v) => v.isEmpty)) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.warning,
            content: Text('Please select or enter a field to save.'),
          ),
        );
        return;
      }

      await notifier.convertScanToSheet(
        rowKey: _keyCtrl.text.trim(),
        rowLabel: _labelCtrl.text.trim(),
        rawOcrText: widget.ocrResult?.rawText ?? mainVal,
        confirmedValue: mainVal,
        digitConfidences: widget.ocrResult?.digitConfidences ?? const [],
        overallConfidence: widget.ocrResult?.overallConfidence ?? 0.9,
        croppedProofBytes: widget.proofBytes,
        barcodeValue: widget.ocrResult?.detectedBarcode,
        overrideSheetName: _selectedSheetName,
        overrideTargetColumn: _targetColumn,
        overrideValueType: _valueType,
        multiColumnValues: _matchByKey ? const {} : multiValues,
        multiColumnHeaders: _matchByKey ? const {} : multiHeaders,
        multiColumnTypes: _matchByKey ? const {} : multiTypes,
        matchByKey: _matchByKey,
      );

      if (ref.read(appSettingsProvider).autoVoiceConfirm) {
        ref.read(ttsVoiceServiceProvider).speakConfirmation(
              label: _labelCtrl.text.trim().isNotEmpty
                  ? _labelCtrl.text.trim()
                  : _keyCtrl.text.trim(),
              value: mainVal,
              languageCode: ref.read(localeProvider).languageCode,
            );
      }

      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _convertedToExcel = true;
        _savedRowCount = 1;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not convert to sheet: $e'),
        ),
      );
    }
  }

  Future<void> _convertExcelToGoogleSheet() async {
    if (_isConvertingDrive) return;
    setState(() {
      _isConvertingDrive = true;
      _driveError = null;
    });
    HapticFeedback.mediumImpact();
    try {
      await ref
          .read(workspaceProvider.notifier)
          .syncActiveWorkbookToGoogleDrive(convertToGoogleSheet: true);
      if (!mounted) return;
      setState(() {
        _isConvertingDrive = false;
        _convertedToGoogleSheet = true;
      });
    } on GoogleAuthException catch (e) {
      if (!mounted) return;
      setState(() => _isConvertingDrive = false);
      if (e.requiresScopeAuthorization) {
        await showGoogleDrivePickerSheet(context, ref);
        if (mounted && ref.read(workspaceProvider).googleAccount?.hasDriveAccess == true) {
          await _convertExcelToGoogleSheet();
        }
      } else {
        setState(() => _driveError = e.message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isConvertingDrive = false;
        _driveError = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final preview = ws.excelPreview;
    final scheme = Theme.of(context).colorScheme;
    final sheetNames = preview?.sheetNames.isNotEmpty == true
        ? preview!.sheetNames
        : <String>[_selectedSheetName];
    final availableColCount = (preview?.headers.length ?? 0) > 6
        ? preview!.headers.length
        : 6;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: _convertedToExcel
            ? _buildPostExcelConvertStep(context, ws, preview, scheme)
            : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _FlowStepBar(currentStep: 2),
            const SizedBox(height: 12),
            // Header
            Row(
              children: [
                if (widget.proofBytes != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      widget.proofBytes!,
                      width: 52,
                      height: 44,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                ] else
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.table_chart_rounded,
                      color: AppTheme.accent,
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Convert Scan to Sheet',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        _isTableScan
                            ? '${widget.tableGrid!.cells.length} rows × ${widget.tableGrid!.colCount} columns detected'
                            : (widget.ocrResult?.extractedKeyValues.isNotEmpty ==
                                    true
                                ? '${widget.ocrResult!.extractedKeyValues.length} fields detected'
                                : 'Select sheet & columns to save'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed:
                      _isSaving ? null : () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s16),

            // 1. Destination Sheet Card
            SmartCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        ws.googleExcelConfig != null
                            ? Icons.cloud_done_rounded
                            : Icons.description_outlined,
                        size: 18,
                        color: ws.googleExcelConfig != null
                            ? AppTheme.accent
                            : scheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          preview?.fileName ?? 'Quick_Scan_Sheet.xlsx',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      TextButton(
                        onPressed: _isSaving
                            ? null
                            : () => setState(
                                  () => _creatingNewSheet = !_creatingNewSheet,
                                ),
                        child: Text(
                          _creatingNewSheet ? 'Cancel New' : '+ New Sheet',
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: _isSaving
                            ? null
                            : () async {
                                final p = await pickAndUploadExcelWorkbook(
                                  context,
                                  ref,
                                  activateOnCurrentSession: true,
                                );
                                if (p != null && mounted) {
                                  setState(
                                    () => _selectedSheetName = p.activeSheet,
                                  );
                                }
                              },
                        icon: const Icon(Icons.upload_file_rounded, size: 16),
                        label: const Text('Local File'),
                      ),
                      const SizedBox(width: 4),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: _isSaving
                            ? null
                            : () async {
                                final outcome = await showGoogleDrivePickerSheet(
                                  context,
                                  ref,
                                );
                                if (outcome != null && mounted) {
                                  setState(
                                    () => _selectedSheetName =
                                        outcome.preview.activeSheet,
                                  );
                                }
                              },
                        icon: const Icon(Icons.add_to_drive_rounded, size: 16),
                        label: Text(
                          ws.googleAccount != null ? 'Drive' : 'Google',
                        ),
                      ),
                    ],
                  ),
                  if (_creatingNewSheet) ...[
                    const Divider(height: 18),
                    TextField(
                      controller: _newSheetTitleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'New Sheet Name',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _newTabNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tab Name',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _newHeadersCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Column Headers (comma separated)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed:
                            _isSaving ? null : _createNewSheetAndSelect,
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Create & Use This Sheet'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 2. Worksheet Tab Picker
            Text(
              'Select Tab',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  ...sheetNames.map((tab) {
                    final selected = tab == _selectedSheetName;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(tab),
                        selected: selected,
                        onSelected: (_) => _switchTab(tab),
                      ),
                    );
                  }),
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('New Tab'),
                    onPressed: _isSaving ? null : _addNewTabDialog,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 3. Column / Field Selection & Scanned Content Preview
            if (_isTableScan) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Choose Columns (${_includedTableCols.length}/${widget.tableGrid!.colCount})',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => setState(() {
                      _includedTableCols = {
                        for (var c = 0; c < widget.tableGrid!.colCount; c++) c,
                      };
                      _repackSequentialLetters(
                        _includedTableCols,
                        _tableColLetters,
                        _customColOverrides,
                      );
                    }),
                    child: const Text('All'),
                  ),
                  if (widget.tableGrid!.colCount > 1)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => setState(() {
                        _includedTableCols = {0};
                        _customColOverrides.clear();
                        _repackSequentialLetters(
                          _includedTableCols,
                          _tableColLetters,
                          _customColOverrides,
                        );
                      }),
                      child: const Text('Pick 1st'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(widget.tableGrid!.colCount, (c) {
                  final included = _includedTableCols.contains(c);
                  final targetLetter = _tableColLetters[c] ??
                      ExcelService.indexToColumnLetter(c);
                  final header = c < widget.tableGrid!.detectedHeaders.length
                      ? widget.tableGrid!.detectedHeaders[c]
                      : 'Scan Col ${c + 1}';
                  return InputChip(
                    selected: included,
                    label: Text(
                      included ? '$header → Col $targetLetter' : header,
                    ),
                    deleteIcon: included
                        ? const Icon(Icons.edit_outlined, size: 16)
                        : null,
                    deleteButtonTooltipMessage: 'Change Excel Column',
                    onSelected: (v) {
                      setState(() {
                        if (v) {
                          _includedTableCols.add(c);
                        } else if (_includedTableCols.length > 1) {
                          _includedTableCols.remove(c);
                          _customColOverrides.remove(c);
                        }
                        _repackSequentialLetters(
                          _includedTableCols,
                          _tableColLetters,
                          _customColOverrides,
                        );
                      });
                    },
                    onDeleted: included
                        ? () async {
                            final picked = await _pickExcelColumnLetter(
                              fieldLabel: header,
                              currentLetter: targetLetter,
                              availableColCount: availableColCount,
                              preview: preview,
                            );
                            if (picked != null && mounted) {
                              setState(() {
                                _tableColLetters[c] = picked;
                                _customColOverrides.add(c);
                                _includedTableCols.add(c);
                                _newHeadersCtrl.text = _computeSuggestedHeaders();
                              });
                            }
                          }
                        : null,
                  );
                }),
              ),
              const SizedBox(height: 10),
              // Live preview of ONLY selected columns (tap a row to include/skip it)
              Builder(
                builder: (ctx) {
                  final selectedCols = _includedTableCols.toList()..sort();
                  final previewLimit =
                      widget.tableGrid!.cells.length <= 8 ? widget.tableGrid!.cells.length : 5;
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Excel Preview (tap row to include/skip • ${_includedTableRows.length}/${widget.tableGrid!.cells.length} rows)',
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: 4),
                        for (var r = 0; r < previewLimit; r++)
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => setState(() {
                              if (_includedTableRows.contains(r) &&
                                  _includedTableRows.length > 1) {
                                _includedTableRows.remove(r);
                              } else {
                                _includedTableRows.add(r);
                              }
                            }),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Icon(
                                    _includedTableRows.contains(r)
                                        ? Icons.check_box_rounded
                                        : Icons.check_box_outline_blank_rounded,
                                    size: 16,
                                    color: _includedTableRows.contains(r)
                                        ? scheme.primary
                                        : scheme.outline,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      selectedCols
                                          .map((c) => c < widget.tableGrid!.cells[r].length
                                              ? widget.tableGrid!.cells[r][c]
                                              : '')
                                          .where((s) => s.isNotEmpty)
                                          .join('  •  '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                            decoration: _includedTableRows.contains(r)
                                                ? null
                                                : TextDecoration.lineThrough,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (widget.tableGrid!.cells.length > previewLimit)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '+ ${widget.tableGrid!.cells.length - previewLimit} more rows included...',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ] else ...[
              if (_detectedFields.length >= 2) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Choose Fields to Save (${_selectedFieldIndices.length}/${_detectedFields.length})',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => setState(() {
                        _selectedFieldIndices = {
                          for (var i = 0; i < _detectedFields.length; i++) i,
                        };
                        _repackSequentialLetters(
                          _selectedFieldIndices,
                          _fieldColLetters,
                          _customFieldColOverrides,
                        );
                      }),
                      child: const Text('All'),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => setState(() {
                        _selectedFieldIndices = {0};
                        _customFieldColOverrides.clear();
                        _repackSequentialLetters(
                          _selectedFieldIndices,
                          _fieldColLetters,
                          _customFieldColOverrides,
                        );
                      }),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(_detectedFields.length, (idx) {
                    final f = _detectedFields[idx];
                    final selected = _selectedFieldIndices.contains(idx);
                    final letter = _fieldColLetters[idx] ??
                        ExcelService.indexToColumnLetter(idx);
                    return InputChip(
                      selected: selected,
                      label: Text(
                        selected
                            ? '${f.label}: ${f.value} → Col $letter'
                            : '${f.label}: ${f.value}',
                      ),
                      deleteIcon: selected
                          ? const Icon(Icons.edit_outlined, size: 16)
                          : null,
                      deleteButtonTooltipMessage: 'Change Excel Column',
                      onSelected: (v) {
                        setState(() {
                          if (v) {
                            _selectedFieldIndices.add(idx);
                          } else if (_selectedFieldIndices.length > 1) {
                            _selectedFieldIndices.remove(idx);
                            _customFieldColOverrides.remove(idx);
                          }
                          _repackSequentialLetters(
                            _selectedFieldIndices,
                            _fieldColLetters,
                            _customFieldColOverrides,
                          );
                        });
                      },
                      onDeleted: selected
                          ? () async {
                              final picked = await _pickExcelColumnLetter(
                                fieldLabel: f.label,
                                currentLetter: letter,
                                availableColCount: availableColCount,
                                preview: preview,
                              );
                              if (picked != null && mounted) {
                                setState(() {
                                  _fieldColLetters[idx] = picked;
                                  _customFieldColOverrides.add(idx);
                                  _selectedFieldIndices.add(idx);
                                  _newHeadersCtrl.text = _computeSuggestedHeaders();
                                });
                              }
                            }
                          : null,
                    );
                  }),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Will save to Excel: ${((_selectedFieldIndices.toList()..sort()).map((i) => '${_detectedFields[i].label}=${_detectedFields[i].value} (Col ${_fieldColLetters[i]})')).join('  •  ')}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_detectedFields.length >= 2)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text(
                    'Manual Single-Cell Override (Optional)',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  children: [
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Select Target Column',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 40,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: availableColCount,
                        separatorBuilder: (_, __) => const SizedBox(width: 6),
                        itemBuilder: (_, i) {
                          final letter = ExcelService.indexToColumnLetter(i);
                          final h = (preview != null &&
                                  i < preview.headers.length &&
                                  preview.headers[i].trim().isNotEmpty)
                              ? ': ${preview.headers[i].trim()}'
                              : '';
                          return ChoiceChip(
                            label: Text('Col $letter$h'),
                            selected: _targetColumn == letter,
                            onSelected: (_) {
                              HapticFeedback.selectionClick();
                              setState(() => _targetColumn = letter);
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _keyCtrl,
                            decoration: const InputDecoration(
                              labelText: 'ID / Key (Optional)',
                              hintText: 'e.g. INV-101',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _labelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Label / Item (Optional)',
                              hintText: 'e.g. Supplies',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _valueCtrl,
                      maxLines: 2,
                      minLines: 1,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Scanned Value (Col $_targetColumn)',
                        prefixIcon: const Icon(Icons.edit_note_rounded),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                )
              else ...[
                Text(
                  'Select Target Column',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: availableColCount,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (_, i) {
                      final letter = ExcelService.indexToColumnLetter(i);
                      final h = (preview != null &&
                              i < preview.headers.length &&
                              preview.headers[i].trim().isNotEmpty)
                          ? ': ${preview.headers[i].trim()}'
                          : '';
                      return ChoiceChip(
                        label: Text('Col $letter$h'),
                        selected: _targetColumn == letter,
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          setState(() => _targetColumn = letter);
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _keyCtrl,
                        decoration: const InputDecoration(
                          labelText: 'ID / Key (Optional)',
                          hintText: 'e.g. INV-101',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _labelCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Label / Item (Optional)',
                          hintText: 'e.g. Supplies',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _valueCtrl,
                  maxLines: 2,
                  minLines: 1,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Scanned Value (Col $_targetColumn)',
                    prefixIcon: const Icon(Icons.edit_note_rounded),
                  ),
                ),
              ],
            ],

            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text(
                'Save Options',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Update existing row by ID'),
                  value: _matchByKey,
                  onChanged: (v) => setState(() => _matchByKey = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Auto-save next scans'),
                  value: _rememberForNextScans,
                  onChanged: (v) => setState(() => _rememberForNextScans = v),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Action Buttons
            Row(
              children: [
                if (_isTableScan) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSaving
                          ? null
                          : () {
                              final nav = Navigator.of(context);
                              nav.pop(false);
                              nav.push(
                                MaterialPageRoute(
                                  builder: (_) => TableEditorScreen(
                                    initialGrid: widget.tableGrid,
                                  ),
                                ),
                              );
                            },
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit Grid'),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.accent,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _isSaving ? null : _convertAndSave,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check_circle_rounded),
                    label: Text(
                      _isSaving
                          ? 'Converting...'
                          : (_isTableScan
                              ? 'Convert & Save Rows'
                              : 'Convert & Save to Sheet'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPostExcelConvertStep(
    BuildContext context,
    ScanWorkspaceState ws,
    ExcelWorkbookPreview? preview,
    ColorScheme scheme,
  ) {
    final fileName = preview?.fileName ?? 'Quick_Scan_Sheet.xlsx';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FlowStepBar(currentStep: _convertedToGoogleSheet ? 4 : 3),
        const SizedBox(height: 16),
        SmartCard(
          borderColor: AppTheme.accent.withValues(alpha: 0.5),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: AppTheme.accent,
                  size: 26,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _convertedToGoogleSheet
                          ? 'Converted to Google Sheet!'
                          : 'Saved to Excel!',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$fileName • $_selectedSheetName ($_savedRowCount saved)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_driveError != null) ...[
          const SizedBox(height: 10),
          Text(
            _driveError!,
            style: TextStyle(color: scheme.error, fontSize: 12.5),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor:
                _convertedToGoogleSheet ? AppTheme.accent : scheme.primary,
            foregroundColor: Colors.white,
          ),
          onPressed: (_isConvertingDrive || _convertedToGoogleSheet)
              ? null
              : _convertExcelToGoogleSheet,
          icon: _isConvertingDrive
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(
                  _convertedToGoogleSheet
                      ? Icons.cloud_done_rounded
                      : Icons.add_to_drive_rounded,
                ),
          label: Text(
            _isConvertingDrive
                ? 'Converting to Google Sheet...'
                : (_convertedToGoogleSheet
                    ? 'Saved in Google Drive ✓'
                    : 'Convert to Google Sheet (Drive)'),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            if (preview != null)
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => showExcelWorkbookPreviewSheet(context, preview),
                  icon: const Icon(Icons.table_chart_outlined, size: 18),
                  label: const Text(
                    'View Excel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            if (preview != null) const SizedBox(width: 8),
            if (preview != null)
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final f = File(preview.filePath);
                    if (!await f.exists()) return;
                    await SharePlus.instance.share(
                      ShareParams(
                        files: [XFile(preview.filePath)],
                        text: '${preview.fileName} (${preview.activeSheet})',
                      ),
                    );
                  },
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: const Text(
                    'Share .xlsx',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Done & Scan Next'),
        ),
      ],
    );
  }
}

class _FlowStepBar extends StatelessWidget {
  final int currentStep; // 2 = Excel, 3 = Drive/Google Sheet, 4 = Done

  const _FlowStepBar({required this.currentStep});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _StepChip(label: '1. Scan', done: true, active: false, scheme: scheme),
          SizedBox(
            width: 20,
            child: Divider(color: AppTheme.accent.withValues(alpha: 0.5)),
          ),
          _StepChip(
            label: '2. Excel',
            done: currentStep > 2,
            active: currentStep == 2,
            scheme: scheme,
          ),
          SizedBox(
            width: 20,
            child: Divider(
              color: currentStep >= 3
                  ? AppTheme.accent.withValues(alpha: 0.5)
                  : scheme.outlineVariant,
            ),
          ),
          _StepChip(
            label: '3. Drive Sheet',
            done: currentStep >= 4,
            active: currentStep == 3,
            scheme: scheme,
          ),
        ],
      ),
    );
  }
}

class _StepChip extends StatelessWidget {
  final String label;
  final bool done;
  final bool active;
  final ColorScheme scheme;

  const _StepChip({
    required this.label,
    required this.done,
    required this.active,
    required this.scheme,
  });

  @override
  Widget build(BuildContext context) {
    final color = done
        ? AppTheme.accent
        : (active ? scheme.primary : scheme.onSurface.withValues(alpha: 0.45));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: (done || active) ? 0.12 : 0.05),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: color.withValues(alpha: (done || active) ? 0.45 : 0.2),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (done) ...[
            Icon(Icons.check_circle_rounded, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
