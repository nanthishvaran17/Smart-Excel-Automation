import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../../data/services/ocr_service.dart';
import '../../data/services/table_detector_service.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../../domain/services/validation_engine.dart';
import '../providers/app_providers.dart';
import '../screens/table_editor_screen.dart';
import 'ai_vision_setup_sheet.dart';
import 'excel_power_sheets.dart';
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
  Uint8List? sourceImageBytes,
  bool initialNumbersOnly = false,
  String? sourceFormatLabel,
  String? sourceFileName,
  String? suggestedNewSheetTitle,
  bool defaultCreateNewSheet = false,
  bool confirmOpensExcel = false,
}) {
  return showMobileBottomSheet<bool>(
    context: context,
    isDismissible: true,
    builder: (_) => ScanToSheetPopup(
      ocrResult: ocrResult,
      tableGrid: tableGrid,
      proofBytes: proofBytes,
      sourceImageBytes: sourceImageBytes,
      initialNumbersOnly: initialNumbersOnly,
      sourceFormatLabel: sourceFormatLabel,
      sourceFileName: sourceFileName,
      suggestedNewSheetTitle: suggestedNewSheetTitle,
      defaultCreateNewSheet: defaultCreateNewSheet,
      confirmOpensExcel: confirmOpensExcel,
    ),
  );
}

enum _PostSaveAction {
  openExcel,
  shareExcel,
  scanNext,
  showSummary,
}

class ScanToSheetPopup extends ConsumerStatefulWidget {
  final OcrRecognitionResult? ocrResult;
  final DetectedTableGrid? tableGrid;
  final Uint8List? proofBytes;
  final Uint8List? sourceImageBytes;
  final bool initialNumbersOnly;
  final String? sourceFormatLabel;
  final String? sourceFileName;
  final String? suggestedNewSheetTitle;
  final bool defaultCreateNewSheet;
  final bool confirmOpensExcel;

  const ScanToSheetPopup({
    super.key,
    this.ocrResult,
    this.tableGrid,
    this.proofBytes,
    this.sourceImageBytes,
    this.initialNumbersOnly = false,
    this.sourceFormatLabel,
    this.sourceFileName,
    this.suggestedNewSheetTitle,
    this.defaultCreateNewSheet = false,
    this.confirmOpensExcel = false,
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

  // For table scans: detected col index -> target Excel column letter & editable header
  late Map<int, String> _tableColLetters;
  late Map<int, String> _tableHeaders;
  late Set<int> _includedTableCols;
  final Set<int> _customColOverrides = {};
  late Set<int> _includedTableRows;
  bool _useFirstRowAsHeaders = false;

  // For form/text/card scans with multiple detected fields (e.g. Name, Reg, Mark)
  late List<({String label, String value, ColumnValueType type})> _detectedFields;
  late Set<int> _selectedFieldIndices;
  late Map<int, String> _fieldColLetters;
  late Map<int, String> _fieldHeaders;
  final Set<int> _customFieldColOverrides = {};

  DetectedTableGrid? _unfilteredTableGrid;
  DetectedTableGrid? _activeTableGrid;
  String _unfilteredSingleValue = '';
  bool _numbersOnly = false;
  bool _appendAutoTotal = false;
  bool _isRunningAiRescan = false;

  bool _matchByKey = false;
  bool _rememberForNextScans = false;
  bool _isSaving = false;
  bool _convertedToExcel = false;
  bool _isConvertingDrive = false;
  bool _convertedToGoogleSheet = false;
  String? _driveError;
  int _savedRowCount = 0;

  // Progressive disclosure toggles so the default popup stays calm & uncluttered
  bool _showSheetOptions = false;
  bool _showCustomizeColumns = false;
  bool _showSingleCellOptions = false;

  // For creating a new sheet inline
  bool _creatingNewSheet = false;
  late bool _createNewWorkbookOnConfirm;
  late TextEditingController _newSheetTitleCtrl;
  late TextEditingController _newTabNameCtrl;
  late TextEditingController _newHeadersCtrl;

  bool get _isTableScan =>
      _activeTableGrid != null && _activeTableGrid!.cells.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _initFromWidget(isInit: true);
  }

  @override
  void didUpdateWidget(covariant ScanToSheetPopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tableGrid != oldWidget.tableGrid ||
        widget.ocrResult != oldWidget.ocrResult) {
      _initFromWidget(isInit: false);
    }
  }

  void _initFromWidget({required bool isInit}) {
    _unfilteredTableGrid = widget.tableGrid;
    _numbersOnly = widget.initialNumbersOnly;
    _activeTableGrid = (_numbersOnly && widget.tableGrid != null)
        ? TableDetectorService.toNumbersOnlyGrid(widget.tableGrid!)
        : widget.tableGrid;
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
    final initialKey = ocr?.detectedKey ?? '';
    final initialLabel = ocr?.detectedLabel ??
        (ocr != null && ocr.extractedLines.length > 1
            ? ocr.extractedLines.first
            : '');
    final initialValue = ocr?.filteredValue ?? '';
    _unfilteredSingleValue = initialValue;
    final displayInitialValue = _numbersOnly
        ? ValidationEngine().extractNumbersOnly(initialValue)
        : initialValue;

    if (isInit) {
      _keyCtrl = TextEditingController(text: initialKey);
      _labelCtrl = TextEditingController(text: initialLabel);
      _valueCtrl = TextEditingController(text: displayInitialValue);
    } else {
      _keyCtrl.text = initialKey;
      _labelCtrl.text = initialLabel;
      _valueCtrl.text = displayInitialValue;
    }

    final colCount = _isTableScan ? _activeTableGrid!.colCount : 0;
    _tableColLetters = {
      for (var c = 0; c < colCount; c++)
        c: ExcelService.indexToColumnLetter(c),
    };
    _tableHeaders = {
      for (var c = 0; c < colCount; c++)
        c: (c < _activeTableGrid!.detectedHeaders.length &&
                _activeTableGrid!.detectedHeaders[c].trim().isNotEmpty)
            ? _activeTableGrid!.detectedHeaders[c].trim()
            : 'Column ${ExcelService.indexToColumnLetter(c)}',
    };
    _includedTableCols = {for (var c = 0; c < colCount; c++) c};
    _includedTableRows = _isTableScan
        ? {for (var r = 0; r < _activeTableGrid!.cells.length; r++) r}
        : <int>{};

    _detectedFields = _isTableScan ? const [] : _extractSelectableFields(ocr);
    _selectedFieldIndices = {
      for (var i = 0; i < _detectedFields.length; i++) i,
    };
    _fieldColLetters = {
      for (var i = 0; i < _detectedFields.length; i++)
        i: ExcelService.indexToColumnLetter(i),
    };
    _fieldHeaders = {
      for (var i = 0; i < _detectedFields.length; i++)
        i: _detectedFields[i].label,
    };

    final suggestedHeaders = _computeSuggestedHeaders();
    final initialNewTitle =
        (widget.suggestedNewSheetTitle?.trim().isNotEmpty == true)
            ? widget.suggestedNewSheetTitle!.trim()
            : ExcelService.defaultSheetBaseName();
    _createNewWorkbookOnConfirm = widget.defaultCreateNewSheet;

    if (isInit) {
      _newSheetTitleCtrl = TextEditingController(
        text: initialNewTitle,
      );
      _newTabNameCtrl = TextEditingController(text: 'Sheet1');
      _newHeadersCtrl = TextEditingController(text: suggestedHeaders);
    } else {
      _newSheetTitleCtrl.text = initialNewTitle;
      _newHeadersCtrl.text = suggestedHeaders;
      _customColOverrides.clear();
      _customFieldColOverrides.clear();
      _useFirstRowAsHeaders = false;
      _matchByKey = false;
      _showSheetOptions = false;
      _showCustomizeColumns = false;
      _showSingleCellOptions = false;
      _creatingNewSheet = false;
    }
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
          .map((c) => _tableHeaders[c]?.trim() ?? 'Col ${c + 1}')
          .where((h) => h.isNotEmpty)
          .toList();
      if (headers.isNotEmpty) return headers.join(', ');
    }
    if (_detectedFields.isNotEmpty && _selectedFieldIndices.isNotEmpty) {
      final sorted = _selectedFieldIndices.toList()..sort();
      return sorted
          .map((i) => (_fieldHeaders[i]?.trim().isNotEmpty == true)
              ? _fieldHeaders[i]!.trim()
              : _detectedFields[i].label)
          .join(', ');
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

  void _toggleNumbersOnly(bool enable) {
    HapticFeedback.selectionClick();
    setState(() {
      _numbersOnly = enable;
      if (_unfilteredTableGrid != null) {
        final nextGrid = enable
            ? TableDetectorService.toNumbersOnlyGrid(_unfilteredTableGrid!)
            : _unfilteredTableGrid!;
        _activeTableGrid = nextGrid;
        _customColOverrides.clear();
        _tableColLetters = {
          for (var c = 0; c < nextGrid.colCount; c++)
            c: ExcelService.indexToColumnLetter(c),
        };
        _tableHeaders = {
          for (var c = 0; c < nextGrid.colCount; c++)
            c: (c < nextGrid.detectedHeaders.length &&
                    nextGrid.detectedHeaders[c].trim().isNotEmpty)
                ? nextGrid.detectedHeaders[c].trim()
                : 'Column ${ExcelService.indexToColumnLetter(c)}',
        };
        _includedTableCols = {for (var c = 0; c < nextGrid.colCount; c++) c};
        _includedTableRows = {for (var r = 0; r < nextGrid.cells.length; r++) r};
        _newHeadersCtrl.text = _computeSuggestedHeaders();
      } else if (enable) {
        final srcText = widget.ocrResult?.rawText ?? _unfilteredSingleValue;
        final nums = OcrService.extractCleanNumbers(srcText);
        if (nums.length >= 2) {
          final numGrid = TableDetectorService.buildNumbersGridFromText(srcText);
          _activeTableGrid = numGrid;
          _customColOverrides.clear();
          _tableColLetters = {0: 'A'};
          _tableHeaders = {
            0: numGrid.detectedHeaders.isNotEmpty
                ? numGrid.detectedHeaders.first
                : 'Number',
          };
          _includedTableCols = {0};
          _includedTableRows = {
            for (var r = 0; r < numGrid.cells.length; r++) r,
          };
          _newHeadersCtrl.text = _computeSuggestedHeaders();
        } else {
          final cleaned = ValidationEngine().extractNumbersOnly(
            _unfilteredSingleValue.isNotEmpty ? _unfilteredSingleValue : srcText,
          );
          if (cleaned.isNotEmpty) _valueCtrl.text = cleaned;
          _valueType = ColumnValueType.number;
        }
      } else {
        _activeTableGrid = null;
        _valueCtrl.text = _unfilteredSingleValue;
      }
    });
  }

  void _toggleUseFirstRowAsHeaders(bool enable) {
    if (!_isTableScan || _activeTableGrid!.cells.length < 2) return;
    final firstRow = _activeTableGrid!.cells.first;
    setState(() {
      _useFirstRowAsHeaders = enable;
      if (enable) {
        for (var c = 0; c < _activeTableGrid!.colCount; c++) {
          final raw = c < firstRow.length ? firstRow[c].trim() : '';
          if (raw.isNotEmpty) {
            _tableHeaders[c] = raw;
          }
        }
        _includedTableRows.remove(0);
      } else {
        for (var c = 0; c < _activeTableGrid!.colCount; c++) {
          _tableHeaders[c] = (c < _activeTableGrid!.detectedHeaders.length &&
                  _activeTableGrid!.detectedHeaders[c].trim().isNotEmpty)
              ? _activeTableGrid!.detectedHeaders[c].trim()
              : 'Column ${ExcelService.indexToColumnLetter(c)}';
        }
        _includedTableRows.add(0);
      }
      _newHeadersCtrl.text = _computeSuggestedHeaders();
    });
  }

  Future<void> _reprocessWithAiVision() async {
    final imageBytes = widget.sourceImageBytes ?? widget.proofBytes;
    if (imageBytes == null || imageBytes.isEmpty) return;
    setState(() => _isRunningAiRescan = true);
    try {
      final ws = ref.read(workspaceProvider);
      final aiGrid =
          await ref.read(aiVisionOcrServiceProvider).extractStructuredTableWithAi(
                imageBytes: imageBytes,
                hintContext: ws.excelPreview?.headers.join(', '),
              );
      if (!mounted) return;
      setState(() {
        _unfilteredTableGrid = aiGrid;
        _activeTableGrid = _numbersOnly
            ? TableDetectorService.toNumbersOnlyGrid(aiGrid)
            : aiGrid;
        _useFirstRowAsHeaders = false;
        _customColOverrides.clear();
        final gridNow = _activeTableGrid!;
        _tableColLetters = {
          for (var c = 0; c < gridNow.colCount; c++)
            c: ExcelService.indexToColumnLetter(c),
        };
        _tableHeaders = {
          for (var c = 0; c < gridNow.colCount; c++)
            c: (c < gridNow.detectedHeaders.length &&
                    gridNow.detectedHeaders[c].trim().isNotEmpty)
                ? gridNow.detectedHeaders[c].trim()
                : 'Column ${ExcelService.indexToColumnLetter(c)}',
        };
        _includedTableCols = {for (var c = 0; c < gridNow.colCount; c++) c};
        _includedTableRows = {for (var r = 0; r < gridNow.cells.length; r++) r};
        _newHeadersCtrl.text = _computeSuggestedHeaders();
        _isRunningAiRescan = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isRunningAiRescan = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('AI Vision re-scan failed: $e'),
        ),
      );
    }
  }

  Future<({String headerName, String columnLetter})?> _editColumnMappingSheet({
    required String currentHeader,
    required String currentLetter,
    required int availableColCount,
    required ExcelWorkbookPreview? preview,
  }) async {
    final headerCtrl = TextEditingController(text: currentHeader);
    var selectedLetter = currentLetter;

    final result = await showMobileBottomSheet<({String headerName, String columnLetter})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            AppTheme.s16,
            AppTheme.s8,
            AppTheme.s16,
            MediaQuery.viewInsetsOf(ctx).bottom + AppTheme.s24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.view_column_outlined, color: AppTheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Edit Column Header & Target',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: headerCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Excel Header Name',
                    prefixIcon: Icon(Icons.title_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Destination Excel Column',
                  style: Theme.of(ctx).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(availableColCount, (i) {
                    final ltr = ExcelService.indexToColumnLetter(i);
                    final existing = (preview != null &&
                            i < preview.headers.length &&
                            preview.headers[i].trim().isNotEmpty)
                        ? ' (${preview.headers[i].trim()})'
                        : '';
                    return ChoiceChip(
                      label: Text('Col $ltr$existing'),
                      selected: selectedLetter == ltr,
                      onSelected: (_) => setSheetState(() => selectedLetter = ltr),
                    );
                  }),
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
                        onPressed: () {
                          final h = headerCtrl.text.trim();
                          Navigator.pop(ctx, (
                            headerName: h.isEmpty ? currentHeader : h,
                            columnLetter: selectedLetter,
                          ));
                        },
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('Apply'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    headerCtrl.dispose();
    return result;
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
    String? tabName;
    try {
      tabName = await showMobileBottomSheet<String>(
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
    } finally {
      ctrl.dispose();
    }
    if (tabName != null && tabName.isNotEmpty) {
      try {
        final headers = _computeSuggestedHeaders()
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final preview = await ref
            .read(workspaceProvider.notifier)
            .addSheetTabAndSelect(tabName: tabName, headers: headers);
        if (mounted) {
          setState(() => _selectedSheetName = preview.activeSheet);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.danger,
              content: Text('Could not create tab: $e'),
            ),
          );
        }
      }
    }
  }

  static bool _isGenericHeaderLabel(String header) {
    final norm = header.trim().toLowerCase();
    return norm.isEmpty ||
        RegExp(r'^col(?:umn)?\s*[a-z0-9]+$').hasMatch(norm) ||
        const {
          'value',
          'notes',
          'details',
          'label',
          'item',
        }.contains(norm);
  }

  static bool _headersCompatible(String existing, String scanned) {
    final a = existing.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').trim();
    final b = scanned.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').trim();
    if (a.isEmpty || b.isEmpty) return true;
    if (a == b || a.contains(b) || b.contains(a)) return true;
    final wordsA = a.split(RegExp(r'\s+')).where((w) => w.length >= 2).toSet();
    final wordsB = b.split(RegExp(r'\s+')).where((w) => w.length >= 2).toSet();
    return wordsA.intersection(wordsB).isNotEmpty;
  }

  bool _hasHeaderMismatchWithActiveTab(ExcelWorkbookPreview? preview) {
    if (preview == null || preview.totalDataRows == 0) return false;
    if (preview.headers.every((h) => h.trim().isEmpty)) return false;

    final pairs = <(int excelIdx, String scannedHeader)>[];
    if (_isTableScan) {
      final cols = _includedTableCols.toList()..sort();
      for (final c in cols) {
        final ltr = _tableColLetters[c] ?? ExcelService.indexToColumnLetter(c);
        final h = _tableHeaders[c]?.trim() ?? '';
        pairs.add((ExcelService.columnLetterToIndex(ltr), h));
      }
    } else if (_detectedFields.length >= 2 && !_matchByKey) {
      final cols = _selectedFieldIndices.toList()..sort();
      for (var i = 0; i < cols.length; i++) {
        final idx = cols[i];
        final ltr = _fieldColLetters[idx] ?? ExcelService.indexToColumnLetter(i);
        final h = _fieldHeaders[idx]?.trim() ?? _detectedFields[idx].label;
        pairs.add((ExcelService.columnLetterToIndex(ltr), h));
      }
    }
    if (pairs.isEmpty) return false;

    var compatibleCount = 0;
    var mismatchCount = 0;
    for (final pair in pairs) {
      if (_isGenericHeaderLabel(pair.$2)) continue;
      if (pair.$1 >= preview.headers.length) continue;
      final existing = preview.headers[pair.$1].trim();
      if (_isGenericHeaderLabel(existing)) continue;
      if (_headersCompatible(existing, pair.$2)) {
        compatibleCount++;
      } else {
        mismatchCount++;
      }
    }
    return mismatchCount > 0 && mismatchCount >= compatibleCount;
  }

  Future<void> _switchToCleanNewTab(ExcelWorkbookPreview preview) async {
    setState(() => _isSaving = true);
    try {
      final headers = _computeSuggestedHeaders()
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final lowerJoined = headers.join(' ').toLowerCase();
      final baseName = lowerJoined.contains('phone')
          ? 'Phone_List'
          : 'Scan_${DateTime.now().month}_${DateTime.now().day}';
      final existingNames = preview.sheetNames.map((s) => s.toLowerCase()).toSet();
      var candidate = baseName;
      var suffix = 2;
      while (existingNames.contains(candidate.toLowerCase())) {
        candidate = '${baseName}_$suffix';
        suffix++;
      }
      final updated = await ref
          .read(workspaceProvider.notifier)
          .addSheetTabAndSelect(tabName: candidate, headers: headers);
      if (!mounted) return;
      setState(() {
        _selectedSheetName = updated.activeSheet;
        _customColOverrides.clear();
        _customFieldColOverrides.clear();
        if (_isTableScan) {
          _repackSequentialLetters(
            _includedTableCols,
            _tableColLetters,
            _customColOverrides,
          );
        } else if (_detectedFields.length >= 2) {
          _repackSequentialLetters(
            _selectedFieldIndices,
            _fieldColLetters,
            _customFieldColOverrides,
          );
        }
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not create tab: $e'),
        ),
      );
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

  Future<void> _finishAfterSave({
    required _PostSaveAction action,
    required int savedCount,
  }) async {
    final savedPreview = ref.read(workspaceProvider).excelPreview;
    switch (action) {
      case _PostSaveAction.openExcel:
        if (savedPreview != null) {
          final nav = Navigator.of(context);
          nav.pop(true);
          if (nav.mounted) {
            await showExcelWorkbookPreviewSheet(nav.context, savedPreview);
          }
          return;
        }
        setState(() {
          _isSaving = false;
          _convertedToExcel = true;
          _savedRowCount = savedCount;
        });
      case _PostSaveAction.shareExcel:
        setState(() {
          _isSaving = false;
          _convertedToExcel = true;
          _savedRowCount = savedCount;
        });
        if (savedPreview != null) {
          try {
            await dispatchExcelXlsxShare(
              context: context,
              ref: ref,
              preview: savedPreview,
            );
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AppTheme.danger,
                  content: Text('Share failed: $e'),
                ),
              );
            }
          }
        }
      case _PostSaveAction.scanNext:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            backgroundColor: AppTheme.accent,
            content: Text(
              'Saved $savedCount ${savedCount == 1 ? 'entry' : 'rows'} to Excel!',
            ),
          ),
        );
        Navigator.of(context).pop(true);
      case _PostSaveAction.showSummary:
        setState(() {
          _isSaving = false;
          _convertedToExcel = true;
          _savedRowCount = savedCount;
        });
    }
  }

  Future<void> _convertAndSave({
    _PostSaveAction action = _PostSaveAction.openExcel,
  }) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    HapticFeedback.heavyImpact();

    try {
      ref
          .read(appSettingsProvider.notifier)
          .setSkipPopupQuickConvert(_rememberForNextScans);

      final notifier = ref.read(workspaceProvider.notifier);

      if (_createNewWorkbookOnConfirm) {
        final rawTitle = _newSheetTitleCtrl.text.trim();
        final newTitle = rawTitle.isEmpty
            ? (widget.suggestedNewSheetTitle?.trim().isNotEmpty == true
                ? widget.suggestedNewSheetTitle!.trim()
                : ExcelService.defaultSheetBaseName())
            : rawTitle;
        final tabName = _newTabNameCtrl.text.trim().isEmpty
            ? 'Sheet1'
            : _newTabNameCtrl.text.trim();
        final headers = _computeSuggestedHeaders()
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final created = await notifier.createNewSheetWorkbook(
          title: newTitle,
          sheetName: tabName,
          headers: headers,
        );
        if (!mounted) return;
        _selectedSheetName = created.activeSheet;
      }

      if (_isTableScan) {
        final rawGrid = _activeTableGrid!;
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
        var grid = rawGrid.copyWith(
          cells: filteredCells,
          cellConfidences: filteredConfs,
        );
        if (_appendAutoTotal) {
          grid = TableDetectorService.appendAutoTotalRow(grid);
        }
        final colTypes = TableDetectorService.inferColumnTypes(grid);
        final mapping = <int, ColumnRule>{};
        final sortedCols = _includedTableCols.toList()..sort();
        for (final colIdx in sortedCols) {
          final letter = _tableColLetters[colIdx] ??
              ExcelService.indexToColumnLetter(colIdx);
          final header = _tableHeaders[colIdx]?.trim().isNotEmpty == true
              ? _tableHeaders[colIdx]!.trim()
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
        await _finishAfterSave(action: action, savedCount: written);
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
      if (_detectedFields.length >= 2) {
        final sortedSelected = _selectedFieldIndices.toList()..sort();
        for (var i = 0; i < sortedSelected.length; i++) {
          final idx = sortedSelected[i];
          final field = _detectedFields[idx];
          final letter =
              _fieldColLetters[idx] ?? ExcelService.indexToColumnLetter(i);
          multiValues[letter] = field.value;
          multiHeaders[letter] =
              (_fieldHeaders[idx]?.trim().isNotEmpty == true)
                  ? _fieldHeaders[idx]!.trim()
                  : field.label;
          multiTypes[letter] = field.type;
        }
      } else if (_detectedFields.length == 1 && !_matchByKey) {
        final field = _detectedFields.first;
        final val = _valueCtrl.text.trim().isNotEmpty
            ? _valueCtrl.text.trim()
            : field.value;
        multiValues[_targetColumn] = val;
        multiHeaders[_targetColumn] =
            (_fieldHeaders[0]?.trim().isNotEmpty == true)
                ? _fieldHeaders[0]!.trim()
                : field.label;
        multiTypes[_targetColumn] = _valueType;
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

      final mainVal = multiValues.isNotEmpty && _detectedFields.length >= 2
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
        multiColumnValues: (_matchByKey && _detectedFields.length < 2)
            ? const {}
            : multiValues,
        multiColumnHeaders: (_matchByKey && _detectedFields.length < 2)
            ? const {}
            : multiHeaders,
        multiColumnTypes: (_matchByKey && _detectedFields.length < 2)
            ? const {}
            : multiTypes,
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
      await _finishAfterSave(action: action, savedCount: 1);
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
            // Clean Header
            Row(
              children: [
                if (widget.proofBytes != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      widget.proofBytes!,
                      width: 48,
                      height: 42,
                      fit: BoxFit.cover,
                    ),
                  ),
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
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Ready for Excel',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          if (widget.sourceFormatLabel != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                widget.sourceFormatLabel!,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primary,
                                ),
                              ),
                            ),
                        ],
                      ),
                      Text(
                        _isTableScan
                            ? '${_activeTableGrid!.cells.length} rows × ${_activeTableGrid!.colCount} columns${widget.sourceFileName != null ? ' • ${widget.sourceFileName}' : ' scanned'}'
                            : (_detectedFields.length >= 2
                                ? '${_detectedFields.length} details scanned'
                                : 'Convert now to open or share'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
            const SizedBox(height: 12),

            if (_isRunningAiRescan)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: LinearProgressIndicator(minHeight: 3),
              )
            else if ((_isTableScan &&
                    TableDetectorService.isLikelyGarbledOrSparseOcr(
                      _activeTableGrid!,
                    )) ||
                (!_isTableScan &&
                    (widget.ocrResult?.rawText ?? '').trim().isNotEmpty &&
                    TableDetectorService.isLikelyGarbledRawText(
                      widget.ocrResult!.rawText,
                    )))
              FutureBuilder<bool>(
                future:
                    ref.read(aiVisionOcrServiceProvider).hasConfiguredApiKey(),
                builder: (context, snap) {
                  final hasKey = snap.data == true;
                  final hasImage =
                      (widget.sourceImageBytes ?? widget.proofBytes) != null;
                  if (hasKey && !hasImage) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.warning.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.warning.withValues(alpha: 0.30),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.auto_awesome_rounded,
                            color: AppTheme.warning,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              hasKey
                                  ? 'Tap AI Read for handwriting & Tamil.'
                                  : 'Add Gemini key for handwritten Tamil.',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: _isSaving
                                ? null
                                : () async {
                                    if (hasKey) {
                                      await _reprocessWithAiVision();
                                      return;
                                    }
                                    final saved = await showAiVisionSetupSheet(
                                      context,
                                      ref,
                                    );
                                    if (saved && context.mounted) {
                                      if ((widget.sourceImageBytes ??
                                              widget.proofBytes) !=
                                          null) {
                                        await _reprocessWithAiVision();
                                      } else {
                                        setState(() {});
                                      }
                                    }
                                  },
                            child: Text(hasKey ? 'AI Read' : 'Setup AI'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

            if (preview != null &&
                !_createNewWorkbookOnConfirm &&
                _hasHeaderMismatchWithActiveTab(preview))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppTheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.tab_unselected_rounded,
                        color: AppTheme.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Current tab "$_selectedSheetName" uses different columns (${preview.headers.where((h) => h.trim().isNotEmpty).take(3).join(', ')}). Use a clean tab for this scan?',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: _isSaving
                            ? null
                            : () => _switchToCleanNewTab(preview),
                        child: const Text('Use New Tab'),
                      ),
                    ],
                  ),
                ),
              ),

            // 1. Compact Destination Summary Card (expandable on demand)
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
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _createNewWorkbookOnConfirm
                                  ? 'New Excel: ${_newSheetTitleCtrl.text.trim().isEmpty ? 'Imported_Sheet' : _newSheetTitleCtrl.text.trim()}.xlsx'
                                  : (preview?.fileName ?? 'Quick_Scan_Sheet.xlsx'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              _createNewWorkbookOnConfirm
                                  ? 'Creates fresh .xlsx with auto-detected columns'
                                  : 'Tab: $_selectedSheetName${_rememberForNextScans ? ' • Auto-save on' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                        ),
                        onPressed: _isSaving
                            ? null
                            : () => setState(
                                  () => _showSheetOptions = !_showSheetOptions,
                                ),
                        icon: Icon(
                          _showSheetOptions
                              ? Icons.expand_less_rounded
                              : Icons.tune_rounded,
                          size: 16,
                        ),
                        label: Text(_showSheetOptions ? 'Hide' : 'Change'),
                      ),
                    ],
                  ),
                  if (widget.sourceFormatLabel != null) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.note_add_outlined, size: 15),
                          label: const Text('New Excel (.xlsx)'),
                          selected: _createNewWorkbookOnConfirm,
                          onSelected: _isSaving
                              ? null
                              : (_) => setState(
                                    () => _createNewWorkbookOnConfirm = true,
                                  ),
                        ),
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.table_view_outlined, size: 15),
                          label: Text(
                            'Add to ${preview != null ? ExcelService.cleanDisplayTitle(preview.fileName) : 'Current'}',
                          ),
                          selected: !_createNewWorkbookOnConfirm,
                          onSelected: _isSaving
                              ? null
                              : (_) => setState(
                                    () => _createNewWorkbookOnConfirm = false,
                                  ),
                        ),
                      ],
                    ),
                  ],
                  if (_showSheetOptions) ...[
                    const Divider(height: 18),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.add_rounded, size: 16),
                          label: Text(
                            _creatingNewSheet ? 'Cancel New' : '+ New Sheet',
                          ),
                          onPressed: _isSaving
                              ? null
                              : () => setState(
                                    () =>
                                        _creatingNewSheet = !_creatingNewSheet,
                                  ),
                        ),
                        ActionChip(
                          avatar:
                              const Icon(Icons.upload_file_rounded, size: 16),
                          label: const Text('Local File'),
                          onPressed: _isSaving
                              ? null
                              : () async {
                                  final p = await pickAndUploadExcelWorkbook(
                                    context,
                                    ref,
                                    activateOnCurrentSession: true,
                                    openEditorOnSuccess: false,
                                    allowDocumentConversion: false,
                                    allowMultiple: false,
                                  );
                                  if (p != null && mounted) {
                                    setState(
                                      () => _selectedSheetName = p.activeSheet,
                                    );
                                  }
                                },
                        ),
                        ActionChip(
                          avatar:
                              const Icon(Icons.add_to_drive_rounded, size: 16),
                          label: Text(
                            ws.googleAccount != null ? 'Drive' : 'Google',
                          ),
                          onPressed: _isSaving
                              ? null
                              : () async {
                                  final outcome =
                                      await showGoogleDrivePickerSheet(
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
                        ),
                      ],
                    ),
                    if (_creatingNewSheet) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _newSheetTitleCtrl,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'New Sheet Name',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _newTabNameCtrl,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'Tab Name',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _newHeadersCtrl,
                        decoration: const InputDecoration(
                          isDense: true,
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
                    const SizedBox(height: 10),
                    Text(
                      'Select Tab',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          ...sheetNames.map((tab) {
                            final selected = tab == _selectedSheetName;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(tab),
                                selected: selected,
                                onSelected: (_) => _switchTab(tab),
                              ),
                            );
                          }),
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            avatar: const Icon(Icons.add_rounded, size: 15),
                            label: const Text('New Tab'),
                            onPressed: _isSaving ? null : _addNewTabDialog,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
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
                      onChanged: (v) =>
                          setState(() => _rememberForNextScans = v),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 2. Clean Scanned Content Section (extra mapping tucked behind Customize)
            if (_isTableScan) ...[
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Scanned Table',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Text(
                          '${_includedTableRows.length} rows • ${_includedTableCols.length}/${_activeTableGrid!.colCount} columns selected',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FilterChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.pin_outlined, size: 15),
                          label: const Text('123 Only'),
                          selected: _numbersOnly,
                          onSelected: _isSaving ? null : _toggleNumbersOnly,
                        ),
                        const SizedBox(width: 4),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => setState(
                            () =>
                                _showCustomizeColumns = !_showCustomizeColumns,
                          ),
                          icon: Icon(
                            _showCustomizeColumns
                                ? Icons.expand_less_rounded
                                : Icons.tune_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _showCustomizeColumns ? 'Done' : 'Customize',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Builder(
                builder: (context) {
                  final totals = TableDetectorService.computeColumnTotals(
                    _activeTableGrid!,
                  );
                  if (totals.isEmpty) return const SizedBox.shrink();
                  final primarySum = totals.values.last;
                  final sumText = primarySum == primarySum.roundToDouble()
                      ? primarySum.toInt().toString()
                      : primarySum.toStringAsFixed(2);
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilterChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.functions_rounded, size: 16),
                        label: Text('Add Total Row (Σ $sumText)'),
                        selected: _appendAutoTotal,
                        onSelected: _isSaving
                            ? null
                            : (v) {
                                HapticFeedback.selectionClick();
                                setState(() => _appendAutoTotal = v);
                              },
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 6),
              if (_showCustomizeColumns) ...[
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Choose Columns (${_includedTableCols.length}/${_activeTableGrid!.colCount})',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => setState(() {
                              _includedTableCols = {
                                for (var c = 0;
                                    c < _activeTableGrid!.colCount;
                                    c++)
                                  c,
                              };
                              _repackSequentialLetters(
                                _includedTableCols,
                                _tableColLetters,
                                _customColOverrides,
                              );
                            }),
                            child: const Text('All'),
                          ),
                          if (_activeTableGrid!.colCount > 1)
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: Size.zero,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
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
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                if (_activeTableGrid!.detectedHeaders.isEmpty &&
                    _activeTableGrid!.cells.length >= 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilterChip(
                      selected: _useFirstRowAsHeaders,
                      avatar: const Icon(Icons.table_rows_outlined, size: 16),
                      label: const Text('Use 1st Row as Headers'),
                      onSelected: _toggleUseFirstRowAsHeaders,
                    ),
                  ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: List.generate(_activeTableGrid!.colCount, (c) {
                    final included = _includedTableCols.contains(c);
                    final targetLetter = _tableColLetters[c] ??
                        ExcelService.indexToColumnLetter(c);
                    final header = _tableHeaders[c] ?? 'Column $targetLetter';
                    return InputChip(
                      selected: included,
                      label: Text(
                        included ? '$header → Col $targetLetter' : header,
                      ),
                      deleteIcon: included
                          ? const Icon(Icons.edit_outlined, size: 16)
                          : null,
                      deleteButtonTooltipMessage: 'Edit Header or Column',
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
                              final picked = await _editColumnMappingSheet(
                                currentHeader: header,
                                currentLetter: targetLetter,
                                availableColCount: availableColCount,
                                preview: preview,
                              );
                              if (picked != null && mounted) {
                                setState(() {
                                  _tableHeaders[c] = picked.headerName;
                                  _tableColLetters[c] = picked.columnLetter;
                                  _customColOverrides.add(c);
                                  _includedTableCols.add(c);
                                  _newHeadersCtrl.text =
                                      _computeSuggestedHeaders();
                                });
                              }
                            }
                          : null,
                    );
                  }),
                ),
                const SizedBox(height: 10),
              ],
              // Color-Coded Excel Row, Column & Header Style Preview Card
              _buildColorCodedTablePreview(context, scheme),
              if (_showCustomizeColumns) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _isSaving
                        ? null
                        : () {
                            final nav = Navigator.of(context);
                            nav.pop(false);
                            nav.push(
                              MaterialPageRoute(
                                builder: (_) => TableEditorScreen(
                                  initialGrid: _activeTableGrid,
                                ),
                              ),
                            );
                          },
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit Full Table Grid'),
                  ),
                ),
              ],
            ] else ...[
              if (_detectedFields.length >= 2) ...[
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Detected Fields (${_selectedFieldIndices.length}/${_detectedFields.length})',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          Text(
                            'Tap fields to keep or skip',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => setState(
                        () => _showCustomizeColumns = !_showCustomizeColumns,
                      ),
                      icon: Icon(
                        _showCustomizeColumns
                            ? Icons.expand_less_rounded
                            : Icons.tune_rounded,
                        size: 16,
                      ),
                      label: Text(_showCustomizeColumns ? 'Done' : 'Customize'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_showCustomizeColumns)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: Size.zero,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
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
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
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
                        child: const Text('Pick 1st'),
                      ),
                    ],
                  ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: List.generate(_detectedFields.length, (idx) {
                    final f = _detectedFields[idx];
                    final label = _fieldHeaders[idx] ?? f.label;
                    final selected = _selectedFieldIndices.contains(idx);
                    final letter = _fieldColLetters[idx] ??
                        ExcelService.indexToColumnLetter(idx);
                    return InputChip(
                      selected: selected,
                      label: Text(
                        _showCustomizeColumns && selected
                            ? '$label: ${f.value} → Col $letter'
                            : '$label: ${f.value}',
                      ),
                      deleteIcon: (_showCustomizeColumns && selected)
                          ? const Icon(Icons.edit_outlined, size: 16)
                          : null,
                      deleteButtonTooltipMessage: 'Edit Header or Column',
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
                      onDeleted: (_showCustomizeColumns && selected)
                          ? () async {
                              final picked = await _editColumnMappingSheet(
                                currentHeader: label,
                                currentLetter: letter,
                                availableColCount: availableColCount,
                                preview: preview,
                              );
                              if (picked != null && mounted) {
                                setState(() {
                                  _fieldHeaders[idx] = picked.headerName;
                                  _fieldColLetters[idx] = picked.columnLetter;
                                  _customFieldColOverrides.add(idx);
                                  _selectedFieldIndices.add(idx);
                                  _newHeadersCtrl.text =
                                      _computeSuggestedHeaders();
                                });
                              }
                            }
                          : null,
                    );
                  }),
                ),
                if (_showCustomizeColumns) ...[
                  const SizedBox(height: 8),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text(
                      'Manual Single-Cell Override',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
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
                  ),
                ],
              ] else ...[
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
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilterChip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.pin_outlined, size: 15),
                    label: const Text('Numbers Only (Clean Space/Chars)'),
                    selected: _numbersOnly,
                    onSelected: _isSaving ? null : _toggleNumbersOnly,
                  ),
                ),
                const SizedBox(height: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(
                    () => _showSingleCellOptions = !_showSingleCellOptions,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          size: 16,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _showSingleCellOptions
                                ? 'Hide column & ID fields'
                                : 'Saving to Col $_targetColumn • Change column or add ID',
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                          ),
                        ),
                        Icon(
                          _showSingleCellOptions
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showSingleCellOptions) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Select Target Column',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 38,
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
                          visualDensity: VisualDensity.compact,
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
                            isDense: true,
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
                            isDense: true,
                            labelText: 'Label / Item (Optional)',
                            hintText: 'e.g. Supplies',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ],

            const SizedBox(height: 14),

            // Clear 1-Tap Confirm / Save Buttons
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _isSaving
                    ? null
                    : () => _convertAndSave(
                          action: widget.confirmOpensExcel
                              ? _PostSaveAction.openExcel
                              : _PostSaveAction.showSummary,
                        ),
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_outline_rounded),
                label: Text(
                  _isSaving
                      ? 'Saving to Excel...'
                      : (widget.confirmOpensExcel
                          ? 'Confirm & Open Excel'
                          : 'Save to Excel'),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isSaving
                        ? null
                        : () => _convertAndSave(
                              action: _PostSaveAction.shareExcel,
                            ),
                    icon: const Icon(Icons.share_outlined, size: 18),
                    label: const Text(
                      'Share .xlsx',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _isSaving
                        ? null
                        : () => _convertAndSave(
                              action: _PostSaveAction.scanNext,
                            ),
                    icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                    label: const Text(
                      'Save & Next',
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
    );
  }

  Color _parseHexColor(String hex, Color fallback) {
    final cleaned = hex.trim().replaceFirst('#', '');
    final full = cleaned.length == 6 ? 'FF$cleaned' : cleaned;
    final val = int.tryParse(full, radix: 16);
    return val == null ? fallback : Color(val);
  }

  Future<void> _editTablePreviewCell(int rowIdx, int colIdx) async {
    final grid = _activeTableGrid;
    if (grid == null || rowIdx >= grid.cells.length) return;
    final row = grid.cells[rowIdx];
    final current = colIdx < row.length ? row[colIdx] : '';
    final header = _tableHeaders[colIdx] ??
        'Col ${ExcelService.indexToColumnLetter(colIdx)}';
    final ctrl = TextEditingController(text: current);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Row ${rowIdx + 1} • $header'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Cell Value'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Update'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated == null || !mounted) return;
    setState(() {
      final newCells = [
        for (var r = 0; r < grid.cells.length; r++)
          if (r == rowIdx)
            [
              for (var c = 0; c < grid.colCount; c++)
                c == colIdx
                    ? updated.trim()
                    : (c < grid.cells[r].length ? grid.cells[r][c] : ''),
            ]
          else
            grid.cells[r],
      ];
      final newConfs = [
        for (var r = 0; r < grid.cellConfidences.length; r++)
          if (r == rowIdx)
            [
              for (var c = 0; c < grid.colCount; c++)
                c == colIdx
                    ? 1.0
                    : (c < grid.cellConfidences[r].length
                        ? grid.cellConfidences[r][c]
                        : 0.95),
            ]
          else
            grid.cellConfidences[r],
      ];
      _activeTableGrid = grid.copyWith(
        cells: newCells,
        cellConfidences: newConfs,
      );
      _unfilteredTableGrid = _activeTableGrid;
    });
  }

  Widget _buildColorCodedTablePreview(
    BuildContext context,
    ColorScheme scheme,
  ) {
    final grid = _activeTableGrid!;
    final selectedCols = _includedTableCols.toList()..sort();
    final fmt = ref.watch(
      appSettingsProvider.select((s) => s.excelFormatting),
    );
    final headerBg = fmt.plainWhite
        ? scheme.surfaceContainerHighest
        : _parseHexColor(fmt.headerBgHex, scheme.primary);
    final headerFg = fmt.plainWhite
        ? scheme.onSurface
        : _parseHexColor(fmt.headerTextHex, Colors.white);
    final currentColorName = fmt.plainWhite
        ? 'Normal White'
        : ExcelHeaderColorPreset.presets
            .firstWhere(
              (p) =>
                  p.bgHex.toUpperCase() == fmt.headerBgHex.toUpperCase(),
              orElse: () => const ExcelHeaderColorPreset(
                name: 'Custom',
                bgHex: '#1D4ED8',
                textHex: '#FFFFFF',
              ),
            )
            .name;

    var lowConfCount = 0;
    for (var r = 0; r < grid.cells.length; r++) {
      if (!_includedTableRows.contains(r)) continue;
      for (final c in selectedCols) {
        final conf = (r < grid.cellConfidences.length &&
                c < grid.cellConfidences[r].length)
            ? grid.cellConfidences[r][c]
            : 0.95;
        if (conf < 0.78) lowConfCount++;
      }
    }

    final previewTotals = _appendAutoTotal
        ? TableDetectorService.computeColumnTotals(grid)
        : const <int, double>{};

    const rowNumWidth = 42.0;
    final colWidth = selectedCols.length <= 2 ? 132.0 : 108.0;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.75),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Color Picker Strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
            child: Row(
              children: [
                Icon(Icons.palette_outlined, size: 15, color: scheme.primary),
                const SizedBox(width: 5),
                Text(
                  currentColorName,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 22,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: ExcelHeaderColorPreset.presets.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final preset = ExcelHeaderColorPreset.presets[idx];
                        final isSelected =
                            (preset.isPlainWhite && fmt.plainWhite) ||
                                (!preset.isPlainWhite &&
                                    !fmt.plainWhite &&
                                    fmt.headerBgHex.toUpperCase() ==
                                        preset.bgHex.toUpperCase());
                        final swatch = _parseHexColor(
                          preset.bgHex,
                          Colors.white,
                        );
                        return Tooltip(
                          message: preset.name,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: _isSaving
                                ? null
                                : () {
                                    HapticFeedback.selectionClick();
                                    final nextFmt = preset.isPlainWhite
                                        ? ExcelFormattingOptions.normalWhite(
                                            fontFamily: fmt.fontFamily,
                                            headerFontSize: fmt.headerFontSize,
                                            dataFontSize: fmt.dataFontSize,
                                            borderMode: fmt.borderMode,
                                            borderColorHex: fmt.borderColorHex,
                                          )
                                        : fmt.copyWith(
                                            plainWhite: false,
                                            headerBgHex: preset.bgHex,
                                            headerTextHex: preset.textHex,
                                          );
                                    ref
                                        .read(appSettingsProvider.notifier)
                                        .setExcelFormatting(nextFmt);
                                  },
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: swatch,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isSelected
                                      ? scheme.primary
                                      : scheme.outlineVariant,
                                  width: isSelected ? 2.4 : 1,
                                ),
                              ),
                              child: isSelected
                                  ? Icon(
                                      Icons.check_rounded,
                                      size: 12,
                                      color: _parseHexColor(
                                        preset.textHex,
                                        Colors.black,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Scrollable Row x Column Excel Grid Preview
          if (selectedCols.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Colored Excel Header Row
                  Container(
                    color: headerBg,
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        SizedBox(
                          width: rowNumWidth,
                          child: Text(
                            '#',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: headerFg.withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                        for (final c in selectedCols)
                          SizedBox(
                            width: colWidth,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                '${_tableColLetters[c] ?? ExcelService.indexToColumnLetter(c)} • ${_tableHeaders[c] ?? 'Column ${c + 1}'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: headerFg,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                  // Scrollable Body Rows
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 210),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var r = 0; r < grid.cells.length; r++)
                            InkWell(
                              onTap: _showCustomizeColumns
                                  ? () => setState(() {
                                        if (_includedTableRows.contains(r) &&
                                            _includedTableRows.length > 1) {
                                          _includedTableRows.remove(r);
                                        } else {
                                          _includedTableRows.add(r);
                                        }
                                      })
                                  : null,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: !_includedTableRows.contains(r)
                                      ? scheme.errorContainer
                                          .withValues(alpha: 0.14)
                                      : (r.isOdd
                                          ? scheme.surfaceContainerLow
                                              .withValues(alpha: 0.6)
                                          : Colors.transparent),
                                  border: Border(
                                    bottom: BorderSide(
                                      color: scheme.outlineVariant
                                          .withValues(alpha: 0.35),
                                      width: 0.6,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: rowNumWidth,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 7,
                                        ),
                                        child: _showCustomizeColumns
                                            ? Icon(
                                                _includedTableRows.contains(r)
                                                    ? Icons.check_box_rounded
                                                    : Icons
                                                        .check_box_outline_blank_rounded,
                                                size: 16,
                                                color: _includedTableRows
                                                        .contains(r)
                                                    ? scheme.primary
                                                    : scheme.outline,
                                              )
                                            : Text(
                                                '${r + 1}',
                                                textAlign: TextAlign.center,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color: scheme.outline,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                              ),
                                      ),
                                    ),
                                    for (final c in selectedCols)
                                      _buildPreviewCell(
                                        context: context,
                                        scheme: scheme,
                                        rowIdx: r,
                                        colIdx: c,
                                        width: colWidth,
                                        value: c < grid.cells[r].length
                                            ? grid.cells[r][c]
                                            : '',
                                        confidence:
                                            (r < grid.cellConfidences.length &&
                                                    c <
                                                        grid.cellConfidences[r]
                                                            .length)
                                                ? grid.cellConfidences[r][c]
                                                : 0.95,
                                        skipped:
                                            !_includedTableRows.contains(r),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          if (previewTotals.isNotEmpty)
                            Container(
                              color: AppTheme.accent.withValues(alpha: 0.14),
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: Row(
                                children: [
                                  const SizedBox(
                                    width: rowNumWidth,
                                    child: Text(
                                      'Σ',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        color: AppTheme.accent,
                                      ),
                                    ),
                                  ),
                                  for (var pos = 0;
                                      pos < selectedCols.length;
                                      pos++)
                                    SizedBox(
                                      width: colWidth,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        child: Text(
                                          previewTotals.containsKey(
                                            selectedCols[pos],
                                          )
                                              ? (previewTotals[selectedCols[pos]]! ==
                                                      previewTotals[selectedCols[pos]]!
                                                          .roundToDouble()
                                                  ? previewTotals[
                                                          selectedCols[pos]]!
                                                      .toInt()
                                                      .toString()
                                                  : previewTotals[
                                                          selectedCols[pos]]!
                                                      .toStringAsFixed(2))
                                              : (pos == 0 ? 'TOTAL' : ''),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.accent,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Compact Preview Legend / Tap-to-Edit hint
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.25),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Tap any cell to edit • ${_includedTableRows.length} rows ready',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.72),
                        ),
                  ),
                ),
                if (lowConfCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.warning.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$lowConfCount check',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.warning,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewCell({
    required BuildContext context,
    required ColorScheme scheme,
    required int rowIdx,
    required int colIdx,
    required double width,
    required String value,
    required double confidence,
    required bool skipped,
  }) {
    final isLowConf = confidence < 0.78 && value.trim().isNotEmpty;
    final isNumeric = value.trim().isNotEmpty &&
        double.tryParse(value.trim().replaceAll(',', '')) != null;
    final cellBg = isLowConf
        ? AppTheme.warning.withValues(alpha: 0.16)
        : Colors.transparent;

    return InkWell(
      onTap: _isSaving || _showCustomizeColumns
          ? null
          : () => _editTablePreviewCell(rowIdx, colIdx),
      child: Container(
        width: width,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        decoration: BoxDecoration(
          color: cellBg,
          border: Border(
            left: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.3),
              width: 0.6,
            ),
          ),
        ),
        child: Row(
          children: [
            if (isLowConf) ...[
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: 4),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.warning,
                ),
              ),
            ],
            Expanded(
              child: Text(
                value.trim().isEmpty ? '—' : value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: isNumeric || isLowConf
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: value.trim().isEmpty
                          ? scheme.outline
                          : (isLowConf
                              ? AppTheme.warning
                              : (isNumeric ? scheme.primary : scheme.onSurface)),
                      decoration: skipped ? TextDecoration.lineThrough : null,
                    ),
              ),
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
                  onPressed: () => shareExcelWorkbookSheet(
                    context,
                    ref,
                    preview: preview,
                  ),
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
