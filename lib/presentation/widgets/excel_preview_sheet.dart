import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/document_import_service.dart';
import '../../data/services/excel_automation_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../providers/app_providers.dart';
import 'excel_charts_sheet.dart';
import 'excel_power_sheets.dart';
import 'files_trash_sheet.dart';
import 'google_drive_picker_sheet.dart';
import 'scan_to_sheet_popup.dart';
import 'sheet_access_dialog.dart';
import 'sheet_copilot_sheet.dart';

/// Opens the system file picker for one or many `.xlsx` / `.csv` / document
/// files without Android MIME-type filtering bugs, persists them into app
/// storage, registers Saved Sheets, and gives immediate user feedback.
Future<ExcelWorkbookPreview?> pickAndUploadExcelWorkbook(
  BuildContext context,
  WidgetRef ref, {
  bool activateOnCurrentSession = false,
  bool openEditorOnSuccess = false,
  bool allowDocumentConversion = true,
  bool allowMultiple = true,
}) async {
  var dialogOpen = false;
  try {
    final List<PlatformFile> pickedFiles;
    if (allowMultiple) {
      pickedFiles = await FilePicker.pickFiles(type: FileType.any);
    } else {
      final single = await FilePicker.pickFile(type: FileType.any);
      pickedFiles = single == null ? const <PlatformFile>[] : <PlatformFile>[single];
    }
    if (pickedFiles.isEmpty) return null;

    if (pickedFiles.length > 1) {
      if (!context.mounted) return null;
      return await _importMultiplePickedFiles(
        context,
        ref,
        pickedFiles,
        allowDocumentConversion: allowDocumentConversion,
        openEditorOnSuccess: openEditorOnSuccess,
      );
    }

    final picked = pickedFiles.first;

    var pickedBytes =
        await picked.readAsBytes().catchError((_) => Uint8List(0));
    if (pickedBytes.isEmpty &&
        picked.path != null &&
        picked.path!.trim().isNotEmpty) {
      try {
        final f = File(picked.path!);
        if (await f.exists()) {
          pickedBytes = await f.readAsBytes();
        }
      } catch (_) {}
    }

    final ext = p.extension(picked.name).toLowerCase();
    const directMarkupOrLegacyExts = {
      '.xls',
      '.ods',
      '.fods',
      '.xltx',
      '.xltm',
      '.xlam',
      '.tab',
      '.prn',
      '.dat',
      '.html',
      '.htm',
      '.xml',
    };
    final isNativeSheet = DocumentImportService.isNativeSpreadsheet(
          picked.name,
          bytes: pickedBytes.isNotEmpty ? pickedBytes : null,
        ) ||
        directMarkupOrLegacyExts.contains(ext);

    if (!isNativeSheet && allowDocumentConversion && context.mounted) {
      final progressNotifier = ValueNotifier<String>(
        'Scanning "${picked.name}"...',
      );
      dialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dCtx) => PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.6),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: ValueListenableBuilder<String>(
                    valueListenable: progressNotifier,
                    builder: (_, msg, __) => Text(
                      msg,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ).whenComplete(() => dialogOpen = false);

      final defaultNumbersOnly =
          ref.read(workspaceProvider).activeSession?.valueType ==
              ColumnValueType.number;
      DocumentImportExtraction extraction;
      try {
        final importer = ref.read(documentImportServiceProvider);
        final settings = ref.read(appSettingsProvider);
        extraction = await importer.extractFromFile(
          sourcePath: picked.path,
          bytes: pickedBytes.isNotEmpty ? pickedBytes : null,
          originalFileName: picked.name,
          ocrService: ref.read(ocrServiceProvider),
          tableDetector: ref.read(tableDetectorServiceProvider),
          aiVisionService: ref.read(aiVisionOcrServiceProvider),
          useAiVision: settings.useAiVisionOcr,
          numbersOnly: defaultNumbersOnly,
          hintContext: ref.read(workspaceProvider).excelPreview?.headers.join(', '),
          onProgress: (msg) => progressNotifier.value = msg,
        );
      } finally {
        progressNotifier.dispose();
        if (dialogOpen && context.mounted) {
          Navigator.of(context, rootNavigator: true).pop();
          dialogOpen = false;
        }
      }

      if (!context.mounted) return null;
      if (!extraction.isDirectWorkbook) {
        final confirmed = await showScanToSheetPopup(
          context,
          tableGrid: extraction.tableGrid,
          ocrResult: extraction.ocrResult,
          proofBytes: extraction.previewImageBytes,
          sourceImageBytes: extraction.previewImageBytes,
          initialNumbersOnly: defaultNumbersOnly,
          sourceFormatLabel: extraction.formatLabel,
          sourceFileName: extraction.sourceFileName,
          suggestedNewSheetTitle: extraction.suggestedSheetTitle,
          defaultCreateNewSheet: true,
          confirmOpensExcel: openEditorOnSuccess,
        );
        if (confirmed == true) {
          return ref.read(workspaceProvider).excelPreview;
        }
        return null;
      }
    }

    if (context.mounted) {
      dialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dCtx) => PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.6),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    'Opening "${picked.name}"...',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ).whenComplete(() => dialogOpen = false);
    }

    final ExcelWorkbookPreview preview;
    try {
      preview = await ref
          .read(workspaceProvider.notifier)
          .uploadWorkbookFromPickedFile(
            sourcePath: picked.path,
            bytes: pickedBytes.isNotEmpty ? pickedBytes : null,
            originalFileName: picked.name,
            activateOnCurrentSession: activateOnCurrentSession,
          );
    } finally {
      if (dialogOpen && context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        dialogOpen = false;
      }
    }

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
      if (openEditorOnSuccess) {
        await showExcelWorkbookPreviewSheet(context, preview);
      }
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

Future<ExcelWorkbookPreview?> _importMultiplePickedFiles(
  BuildContext context,
  WidgetRef ref,
  List<PlatformFile> pickedFiles, {
  required bool allowDocumentConversion,
  required bool openEditorOnSuccess,
}) async {
  final progressNotifier = ValueNotifier<String>(
    'Importing 1 of ${pickedFiles.length}...',
  );
  var dialogOpen = false;
  if (context.mounted) {
    dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.6),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: progressNotifier,
                  builder: (_, msg, __) => Text(
                    msg,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() => dialogOpen = false);
  }

  final notifier = ref.read(workspaceProvider.notifier);
  final importer = ref.read(documentImportServiceProvider);
  final settings = ref.read(appSettingsProvider);
  final imported = <BatchWorkbookUploadItem>[];
  final failed = <String, String>{};

  try {
    final directBatch = <BatchUploadItemInput>[];
    final docFiles = <(PlatformFile, Uint8List)>[];

    for (var i = 0; i < pickedFiles.length; i++) {
      final pf = pickedFiles[i];
      progressNotifier.value =
          'Checking ${i + 1} of ${pickedFiles.length}: ${pf.name}';
      var bytes = await pf.readAsBytes().catchError((_) => Uint8List(0));
      if (bytes.isEmpty &&
          pf.path != null &&
          pf.path!.trim().isNotEmpty) {
        try {
          final f = File(pf.path!);
          if (await f.exists()) bytes = await f.readAsBytes();
        } catch (_) {}
      }
      final ext = p.extension(pf.name).toLowerCase();
      final isDirect = DocumentImportService.isNativeSpreadsheet(
            pf.name,
            bytes: bytes.isNotEmpty ? bytes : null,
          ) ||
          ext == '.xls' ||
          ext == '.ods' ||
          ext == '.fods' ||
          ext == '.html' ||
          ext == '.htm' ||
          ext == '.xml';
      if (isDirect) {
        directBatch.add(
          BatchUploadItemInput(
            sourcePath: pf.path,
            bytes: bytes.isNotEmpty ? bytes : null,
            originalFileName: pf.name,
          ),
        );
      } else {
        docFiles.add((pf, bytes));
      }
    }

    if (directBatch.isNotEmpty) {
      final res = await notifier.uploadMultipleWorkbooksFromFiles(
        directBatch,
        activateLast: docFiles.isEmpty,
        onProgress: (idx, total, name) {
          progressNotifier.value = 'Saving sheet ${idx + 1}/$total: $name';
        },
      );
      imported.addAll(res.imported);
      failed.addAll(res.failed);
    }

    if (docFiles.isNotEmpty) {
      final defaultNumbersOnly =
          ref.read(workspaceProvider).activeSession?.valueType ==
              ColumnValueType.number;
      for (var i = 0; i < docFiles.length; i++) {
        final (pf, bytes) = docFiles[i];
        progressNotifier.value =
            'Converting ${i + 1}/${docFiles.length}: ${pf.name}';
        if (!allowDocumentConversion) {
          failed[pf.name] = 'Not a native spreadsheet file.';
          continue;
        }
        try {
          final extraction = await importer.extractFromFile(
            sourcePath: pf.path,
            bytes: bytes.isNotEmpty ? bytes : null,
            originalFileName: pf.name,
            ocrService: ref.read(ocrServiceProvider),
            tableDetector: ref.read(tableDetectorServiceProvider),
            aiVisionService: ref.read(aiVisionOcrServiceProvider),
            useAiVision: settings.useAiVisionOcr,
            numbersOnly: defaultNumbersOnly,
          );
          if (extraction.isDirectWorkbook) {
            final res = await notifier.uploadMultipleWorkbooksFromFiles(
              [
                BatchUploadItemInput(
                  sourcePath: pf.path,
                  bytes: bytes.isNotEmpty ? bytes : null,
                  originalFileName: pf.name,
                ),
              ],
              activateLast: i == docFiles.length - 1,
            );
            imported.addAll(res.imported);
            failed.addAll(res.failed);
          } else {
            final grid = extraction.tableGrid;
            if (grid != null && grid.cells.isNotEmpty) {
              final maxCols = grid.cells.fold<int>(
                0,
                (m, r) => math.max(m, r.length),
              );
              final headers = grid.detectedHeaders.isNotEmpty
                  ? grid.detectedHeaders
                  : List<String>.generate(
                      maxCols,
                      (c) => 'Column ${ExcelService.indexToColumnLetter(c)}',
                    );
              final item = await notifier.importConvertedTableAsSession(
                title: extraction.suggestedSheetTitle,
                headers: headers,
                rows: grid.cells,
                activate: i == docFiles.length - 1,
                reloadAfter: i == docFiles.length - 1,
              );
              imported.add(item);
            } else {
              final lines = (extraction.ocrResult?.rawText ?? '')
                  .split('\n')
                  .map((l) => l.trim())
                  .where((l) => l.isNotEmpty)
                  .toList();
              if (lines.isNotEmpty) {
                final item = await notifier.importConvertedTableAsSession(
                  title: extraction.suggestedSheetTitle,
                  headers: const ['Extracted Text'],
                  rows: lines.map((l) => [l]).toList(),
                  activate: i == docFiles.length - 1,
                  reloadAfter: i == docFiles.length - 1,
                );
                imported.add(item);
              } else {
                failed[pf.name] = 'No readable table rows found.';
              }
            }
          }
        } catch (e) {
          failed[pf.name] = '$e';
        }
      }
      if (imported.isNotEmpty) {
        await notifier.selectSession(imported.last.session);
        await notifier.loadAll(
          skipGoogleSilentAuth: true,
          refreshExcelPreview: false,
        );
      }
    }
  } finally {
    progressNotifier.dispose();
    if (dialogOpen && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      dialogOpen = false;
    }
  }

  if (!context.mounted) return imported.isEmpty ? null : imported.last.preview;

  if (imported.isEmpty) {
    final firstErr = failed.values.isNotEmpty
        ? failed.values.first
        : 'No supported Excel sheets could be imported.';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.danger,
        content: Text(firstErr),
      ),
    );
    return null;
  }

  final selectedPreview = await _showBatchUploadSummarySheet(
    context,
    ref,
    imported: imported,
    failed: failed,
  );
  if (openEditorOnSuccess && selectedPreview != null && context.mounted) {
    await showExcelWorkbookPreviewSheet(context, selectedPreview);
  }
  return selectedPreview ?? imported.last.preview;
}

Future<ExcelWorkbookPreview?> _showBatchUploadSummarySheet(
  BuildContext context,
  WidgetRef ref, {
  required List<BatchWorkbookUploadItem> imported,
  required Map<String, String> failed,
}) {
  return showMobileBottomSheet<ExcelWorkbookPreview?>(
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
              const Icon(Icons.check_circle_rounded, color: AppTheme.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Uploaded ${imported.length} Sheets',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          Text(
            'Tap any sheet below to open or switch to it right away.',
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.42,
            ),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: imported.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (_, i) {
                final item = imported[i];
                final isLast = i == imported.length - 1;
                return Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    dense: true,
                    leading: Icon(
                      Icons.table_chart_rounded,
                      color: isLast ? AppTheme.accent : AppTheme.primary,
                    ),
                    title: Text(
                      item.session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${item.preview.activeSheet} • ${item.preview.totalDataRows} rows',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      isLast ? 'Active' : 'Open',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isLast ? AppTheme.accent : AppTheme.primary,
                      ),
                    ),
                    onTap: () async {
                      await ref
                          .read(workspaceProvider.notifier)
                          .selectSession(item.session);
                      if (ctx.mounted) Navigator.pop(ctx, item.preview);
                    },
                  ),
                );
              },
            ),
          ),
          if (failed.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.danger.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Skipped ${failed.length}: ${failed.entries.map((e) => "${e.key} (${e.value})").join(", ")}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.danger,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              if (imported.length >= 2) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await showMergeOrSplitWorkbooksSheet(
                        context,
                        ref,
                        imported.last.preview,
                        initialSourcePaths: imported
                            .map((e) => e.preview.filePath)
                            .toList(),
                      );
                    },
                    icon: const Icon(Icons.call_merge_rounded, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Merge All'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx, imported.last.preview),
                  child: const Text('Use Active Sheet'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Reusable 1-tap Saved Sheets selector rendered inside Home and Scan pickers
/// so users with multiple uploaded workbooks can switch immediately without
/// backing out to the Sheets tab.
class SavedSheetsQuickPickerList extends StatelessWidget {
  final List<ScanSession> sessions;
  final String? activeSessionId;
  final Future<void> Function(ScanSession session) onSelect;

  const SavedSheetsQuickPickerList({
    super.key,
    required this.sessions,
    required this.activeSessionId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final visible = sessions.take(8).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: Text(
            'Your Uploaded & Saved Sheets (${sessions.length})',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.28,
          ),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: visible.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (_, i) {
              final s = visible[i];
              final isActive = s.id == activeSessionId;
              return Material(
                color: isActive
                    ? AppTheme.primary.withValues(alpha: 0.08)
                    : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onSelect(s),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          isActive
                              ? Icons.check_circle_rounded
                              : Icons.table_chart_outlined,
                          size: 20,
                          color: isActive ? AppTheme.primary : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                ),
                              ),
                              Text(
                                '${s.sheetName} • Col ${s.targetColumn} • ${s.scannedCount} scans',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (isActive)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primary,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Active',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          )
                        else
                          const Icon(Icons.chevron_right_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const Divider(height: 18),
      ],
    );
  }
}

/// Displays a full-screen interactive mobile spreadsheet viewer & editor for any
/// local or Google Drive `.xlsx` workbook (sticky headers & row numbers, tap cells
/// to edit, switch tabs, add rows, or sync edits back to Google Drive / Sheets).
Future<void> showExcelWorkbookPreviewSheet(
  BuildContext context,
  ExcelWorkbookPreview preview, {
  String? initialSearchQuery,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (ctx) => ExcelWorkbookEditorScreen(
        initialPreview: preview,
        initialSearchQuery: initialSearchQuery,
      ),
    ),
  );
}

class ExcelWorkbookEditorScreen extends ConsumerStatefulWidget {
  final ExcelWorkbookPreview initialPreview;
  final String? initialSearchQuery;

  const ExcelWorkbookEditorScreen({
    super.key,
    required this.initialPreview,
    this.initialSearchQuery,
  });

  @override
  ConsumerState<ExcelWorkbookEditorScreen> createState() =>
      _ExcelWorkbookEditorSheetState();
}

class _ExcelWorkbookEditorSheetState
    extends ConsumerState<ExcelWorkbookEditorScreen> {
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
  bool _highlightOnlySearch = true;
  int _activeSearchMatchIdx = 0;
  String? _lastAutoScrolledKey;
  bool _selectionMode = false;
  ({int row, int col})? _selStart;
  ({int row, int col})? _selEnd;
  String? _pendingFormulaToPlace;
  ({int sheetRow, int col, int displayRow, String originalVal})? _editingCell;
  final _formulaBarCtrl = TextEditingController();
  final _formulaBarFocus = FocusNode();
  bool _showFormulaChips = false;
  ExcelWorkbookPreview? _cachedPreviewRef;
  List<List<String>> _cachedEvaluatedRows = const [];
  List<ColumnSummaryStats> _cachedNumericStats = const [];
  SheetAuditReport? _cachedAudit;

  void _ensureSheetAnalysisCache(ExcelAutomationService autoSvc) {
    if (identical(_cachedPreviewRef, _preview) && _cachedAudit != null) {
      return;
    }
    _cachedPreviewRef = _preview;
    _cachedEvaluatedRows = autoSvc.evaluateSheetValues(_preview);
    final summaries = autoSvc.computeColumnSummaries(_preview);
    _cachedNumericStats =
        summaries.where((s) => s.hasNumericData).toList();
    _cachedAudit = autoSvc.auditSheetCells(_preview);
  }

  void _clearSelection() {
    _selStart = null;
    _selEnd = null;
  }

  void _resetTransientEditorState({bool resetSort = false}) {
    _editingCell = null;
    _formulaBarCtrl.clear();
    _showFormulaChips = false;
    _pendingFormulaToPlace = null;
    _selectionMode = false;
    _clearSelection();
    if (resetSort) {
      _sortCol = null;
      _sortOrder = PreviewSortOrder.original;
      _activeSearchMatchIdx = 0;
      _lastAutoScrolledKey = null;
    }
  }

  ({int minR, int maxR, int minC, int maxC})? _normalizedSelection(
    int rowCount,
    int colCount,
  ) {
    if (_selStart == null || _selEnd == null || rowCount == 0 || colCount == 0) {
      return null;
    }
    final r1 = _selStart!.row.clamp(0, rowCount - 1);
    final r2 = _selEnd!.row.clamp(0, rowCount - 1);
    final c1 = _selStart!.col.clamp(0, colCount - 1);
    final c2 = _selEnd!.col.clamp(0, colCount - 1);
    return (
      minR: r1 < r2 ? r1 : r2,
      maxR: r1 > r2 ? r1 : r2,
      minC: c1 < c2 ? c1 : c2,
      maxC: c1 > c2 ? c1 : c2,
    );
  }

  int _oneBasedExcelRowAt(int displayRowIdx, List<int> filteredSheetRowIndices) {
    if (displayRowIdx >= 0 && displayRowIdx < filteredSheetRowIndices.length) {
      return filteredSheetRowIndices[displayRowIdx] + 1;
    }
    return _preview.headerRowIndex + 2 + displayRowIdx;
  }

  String _rangeA1Label(
    ({int minR, int maxR, int minC, int maxC}) bounds,
    List<int> filteredSheetRowIndices,
  ) {
    final cStart = ExcelService.indexToColumnLetter(bounds.minC);
    final cEnd = ExcelService.indexToColumnLetter(bounds.maxC);
    final rStart = _oneBasedExcelRowAt(bounds.minR, filteredSheetRowIndices);
    final rEnd = _oneBasedExcelRowAt(bounds.maxR, filteredSheetRowIndices);
    final startRef = '$cStart$rStart';
    final endRef = '$cEnd$rEnd';
    return startRef == endRef ? startRef : '$startRef:$endRef';
  }

  void _scheduleScrollToCell(
    int targetRow,
    int targetCol,
    List<double> rowHeights,
    List<double> colWidths,
    String scrollKey,
  ) {
    if (_lastAutoScrolledKey == scrollKey) return;
    _lastAutoScrolledKey = scrollKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_vScroll.hasClients && targetRow >= 0 && targetRow < rowHeights.length) {
        var y = 0.0;
        for (var i = 0; i < targetRow; i++) {
          y += rowHeights[i];
        }
        final targetY = (y - 64.0).clamp(
          0.0,
          _vScroll.position.maxScrollExtent,
        );
        _vScroll.animateTo(
          targetY,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
      if (_bodyHScroll.hasClients && targetCol >= 0 && targetCol < colWidths.length) {
        var x = 0.0;
        for (var i = 0; i < targetCol; i++) {
          x += colWidths[i];
        }
        final targetX = (x - 36.0).clamp(
          0.0,
          _bodyHScroll.position.maxScrollExtent,
        );
        _bodyHScroll.animateTo(
          targetX,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _writeFormulaToCell({
    required int sheetRowIndex,
    required int colIndex,
    required String formula,
  }) async {
    HapticFeedback.lightImpact();
    setState(() {
      _isBusy = true;
      _pendingFormulaToPlace = null;
    });
    try {
      final refreshed =
          await ref.read(workspaceProvider.notifier).updateWorkbookCellAndSync(
                rowIndex: sheetRowIndex,
                colIndex: colIndex,
                newValue: formula,
                sheetName: _preview.activeSheet,
              );
      if (mounted) {
        setState(() => _preview = refreshed);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text(
              'Placed $formula in ${ExcelService.indexToColumnLetter(colIndex)}${sheetRowIndex + 1}',
            ),
          ),
        );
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

  Future<void> _showPlaceFormulaActionSheet({
    required String fnName,
    required String rangeA1,
    required ({int minR, int maxR, int minC, int maxC}) bounds,
    required List<int> filteredSheetRowIndices,
    required int colCount,
  }) async {
    final formulaExpr = '=$fnName($rangeA1)';
    final canWriteBelow = bounds.maxR + 1 < filteredSheetRowIndices.length;
    final belowSheetRow =
        canWriteBelow ? filteredSheetRowIndices[bounds.maxR + 1] : null;
    final canWriteRight =
        bounds.minR == bounds.maxR && bounds.maxC + 1 < colCount;
    final rightSheetRow = filteredSheetRowIndices[bounds.maxR];
    final rightCol = bounds.maxC + 1;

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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.functions_rounded, color: AppTheme.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Insert $formulaExpr',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.touch_app_rounded, color: AppTheme.primary),
              title: const Text('Tap Any Cell to Place Formula'),
              subtitle: const Text('Tap any cell on the sheet grid to drop it'),
              onTap: () => Navigator.pop(ctx, 'pick_cell'),
            ),
            if (canWriteBelow && belowSheetRow != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.south_rounded, color: AppTheme.accent),
                title: Text(
                  'Write Below Range (${ExcelService.indexToColumnLetter(bounds.maxC)}${belowSheetRow + 1})',
                ),
                onTap: () => Navigator.pop(ctx, 'below'),
              ),
            if (canWriteRight)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.east_rounded, color: AppTheme.accent),
                title: Text(
                  'Write Beside Row (${ExcelService.indexToColumnLetter(rightCol)}${rightSheetRow + 1})',
                ),
                onTap: () => Navigator.pop(ctx, 'right'),
              ),
            if (bounds.minC == bounds.maxC)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.playlist_add_rounded),
                title: Text(
                  'Append Bottom =$fnName Row',
                ),
                onTap: () => Navigator.pop(ctx, 'append_total'),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy Formula Text'),
              onTap: () => Navigator.pop(ctx, 'copy'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'pick_cell') {
      setState(() {
        _pendingFormulaToPlace = formulaExpr;
        _selectionMode = false;
        _clearSelection();
      });
    } else if (choice == 'below' && belowSheetRow != null) {
      await _writeFormulaToCell(
        sheetRowIndex: belowSheetRow,
        colIndex: bounds.maxC,
        formula: formulaExpr,
      );
    } else if (choice == 'right' && canWriteRight) {
      await _writeFormulaToCell(
        sheetRowIndex: rightSheetRow,
        colIndex: rightCol,
        formula: formulaExpr,
      );
    } else if (choice == 'append_total') {
      final kind = switch (fnName) {
        'AVERAGE' => FormulaSummaryKind.average,
        'COUNT' => FormulaSummaryKind.count,
        'MIN' => FormulaSummaryKind.min,
        'MAX' => FormulaSummaryKind.max,
        _ => FormulaSummaryKind.sum,
      };
      setState(() => _isBusy = true);
      try {
        final updated = await ref
            .read(workspaceProvider.notifier)
            .applyFormulaTotalRow(
              numericColumnIndices: [bounds.minC],
              kind: kind,
            );
        if (mounted) {
          setState(() {
            _preview = updated;
            _clearSelection();
            _selectionMode = false;
          });
        }
      } finally {
        if (mounted) setState(() => _isBusy = false);
      }
    } else if (choice == 'copy') {
      await Clipboard.setData(ClipboardData(text: formulaExpr));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Copied $formulaExpr')),
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _preview = widget.initialPreview;
    final initQ = widget.initialSearchQuery?.trim();
    if (initQ != null && initQ.isNotEmpty) {
      _showSearchAndStats = true;
      _searchCtrl.text = initQ;
    }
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
    _formulaBarCtrl.dispose();
    _formulaBarFocus.dispose();
    _headerHScroll.dispose();
    _bodyHScroll.dispose();
    _vScroll.dispose();
    super.dispose();
  }

  bool get _canEditSheet {
    final ws = ref.read(workspaceProvider);
    return ws.canEditFor(ref.read(authProvider).user);
  }

  bool get _canManageSheetPolicy {
    final ws = ref.read(workspaceProvider);
    return ws.canManagePolicyFor(ref.read(authProvider).user);
  }

  Future<void> _enableEditAccessQuick() async {
    if (!_canManageSheetPolicy) {
      await showSheetAccessDialog(context, ref);
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _isBusy = true);
    try {
      await ref.read(workspaceProvider.notifier).updateActiveSheetAccessMode(
            mode: SheetAccessMode.edit,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text('Edit Access enabled — you can now edit & save!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: AppTheme.danger, content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _showReadOnlyCellSheet({
    required String title,
    required String currentValue,
    int? sheetRowIndex,
    int? colIndex,
    int? displayRow,
  }) async {
    final ws = ref.read(workspaceProvider);
    final user = ref.read(authProvider).user;
    final policy = ws.activeSheetPolicy;
    final reason = policy?.editDeniedReason(
          user,
          activeGoogleEmail: ws.googleAccount?.email,
        ) ??
        'This sheet is read-only.';
    final canManage = ws.canManagePolicyFor(user);

    await showMobileBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return Padding(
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
                  const Icon(
                    Icons.visibility_outlined,
                    color: AppTheme.warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: SelectableText(
                  currentValue.isEmpty ? '(Empty cell)' : currentValue,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: currentValue.isEmpty
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                reason,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: AppTheme.warning,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: currentValue.isEmpty
                        ? null
                        : () async {
                            await Clipboard.setData(
                              ClipboardData(text: currentValue),
                            );
                            if (ctx.mounted) {
                              Navigator.pop(ctx);
                            }
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Cell value copied!'),
                                ),
                              );
                            }
                          },
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('Copy'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: canManage
                        ? FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.accent,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _enableEditAccessQuick();
                              if (mounted &&
                                  _canEditSheet &&
                                  sheetRowIndex != null &&
                                  colIndex != null &&
                                  displayRow != null) {
                                _activateInlineCell(
                                  sheetRowIndex: sheetRowIndex,
                                  colIndex: colIndex,
                                  displayRow: displayRow,
                                  rawVal: currentValue,
                                );
                              }
                            },
                            icon: const Icon(Icons.edit_rounded, size: 17),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Enable Edit Access', maxLines: 1),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await showSheetAccessDialog(context, ref);
                            },
                            icon: const Icon(Icons.lock_outline_rounded,
                                size: 17),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('View Access Info', maxLines: 1),
                            ),
                          ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _activateInlineCell({
    required int sheetRowIndex,
    required int colIndex,
    required int displayRow,
    required String rawVal,
  }) {
    if (!_canEditSheet) {
      final colLtr = ExcelService.indexToColumnLetter(colIndex);
      final colHeader = colIndex < _preview.headers.length &&
              _preview.headers[colIndex].trim().isNotEmpty
          ? _preview.headers[colIndex].trim()
          : 'Col $colLtr';
      _showReadOnlyCellSheet(
        title: '$colHeader ($colLtr${sheetRowIndex + 1})',
        currentValue: rawVal,
        sheetRowIndex: sheetRowIndex,
        colIndex: colIndex,
        displayRow: displayRow,
      );
      return;
    }
    setState(() {
      _editingCell = (
        sheetRow: sheetRowIndex,
        col: colIndex,
        displayRow: displayRow,
        originalVal: rawVal,
      );
      _formulaBarCtrl.text = rawVal;
      _formulaBarCtrl.selection = TextSelection.collapsed(offset: rawVal.length);
      _showFormulaChips = rawVal.trim().startsWith('=');
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _formulaBarFocus.requestFocus();
    });
  }

  void _insertIntoFormulaBar(String snippet, {bool replaceAll = false}) {
    setState(() {
      if (replaceAll || _formulaBarCtrl.text.trim().isEmpty) {
        _formulaBarCtrl.text = snippet;
        _formulaBarCtrl.selection =
            TextSelection.collapsed(offset: _formulaBarCtrl.text.length);
      } else {
        final sel = _formulaBarCtrl.selection;
        final start = sel.isValid
            ? sel.start.clamp(0, _formulaBarCtrl.text.length)
            : _formulaBarCtrl.text.length;
        final end = sel.isValid
            ? sel.end.clamp(start, _formulaBarCtrl.text.length)
            : _formulaBarCtrl.text.length;
        final next = _formulaBarCtrl.text.replaceRange(start, end, snippet);
        _formulaBarCtrl.text = next;
        _formulaBarCtrl.selection =
            TextSelection.collapsed(offset: start + snippet.length);
      }
      if (_formulaBarCtrl.text.trim().startsWith('=')) {
        _showFormulaChips = true;
      }
    });
    _formulaBarFocus.requestFocus();
  }

  Future<void> _commitInlineEdit({
    required List<List<String>> filteredRows,
    required List<int> filteredSheetRowIndices,
    required int colCount,
    int moveRowDelta = 0,
    int moveColDelta = 0,
    bool closeAfter = false,
  }) async {
    final editing = _editingCell;
    if (editing == null) return;
    final nextVal = _formulaBarCtrl.text.trim();
    final changed = nextVal != editing.originalVal.trim();

    if (changed) {
      HapticFeedback.lightImpact();
      setState(() => _isBusy = true);
      try {
        final refreshed = await ref
            .read(workspaceProvider.notifier)
            .updateWorkbookCellAndSync(
              rowIndex: editing.sheetRow,
              colIndex: editing.col,
              newValue: nextVal,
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
        return;
      } finally {
        if (mounted) setState(() => _isBusy = false);
      }
    }

    if (!mounted) return;
    if (closeAfter) {
      setState(() {
        _editingCell = null;
        _showFormulaChips = false;
      });
      _formulaBarFocus.unfocus();
      return;
    }

    if (moveRowDelta != 0 || moveColDelta != 0) {
      var nextDisplayRow = editing.displayRow + moveRowDelta;
      var nextCol = editing.col + moveColDelta;
      if (nextCol >= colCount) {
        nextCol = 0;
        nextDisplayRow++;
      }
      if (nextDisplayRow >= 0 &&
          nextDisplayRow < filteredSheetRowIndices.length &&
          nextCol >= 0 &&
          nextCol < colCount) {
        final targetSheetRow = filteredSheetRowIndices[nextDisplayRow];
        final origIdx = _preview.sampleRowSheetIndices.indexOf(targetSheetRow);
        final targetRaw = (origIdx >= 0 &&
                origIdx < _preview.sampleRows.length &&
                nextCol < _preview.sampleRows[origIdx].length)
            ? _preview.sampleRows[origIdx][nextCol]
            : (nextDisplayRow < filteredRows.length &&
                    nextCol < filteredRows[nextDisplayRow].length
                ? filteredRows[nextDisplayRow][nextCol]
                : '');
        _activateInlineCell(
          sheetRowIndex: targetSheetRow,
          colIndex: nextCol,
          displayRow: nextDisplayRow,
          rawVal: targetRaw,
        );
        return;
      }
    }

    setState(() {
      _editingCell = (
        sheetRow: editing.sheetRow,
        col: editing.col,
        displayRow: editing.displayRow,
        originalVal: nextVal,
      );
    });
  }

  Widget _buildInlineFormulaBar(
    BuildContext context, {
    required ColorScheme scheme,
    required List<List<String>> filteredRows,
    required List<int> filteredSheetRowIndices,
    required int colCount,
  }) {
    final editing = _editingCell!;
    final colLtr = ExcelService.indexToColumnLetter(editing.col);
    final excelRow = editing.sheetRow + 1;
    final cellRef = '$colLtr$excelRow';
    final isFormulaMode = _formulaBarCtrl.text.trim().startsWith('=');

    final firstDataRow = _preview.headerRowIndex + 2;
    var lastDataRow = _preview.sampleRowSheetIndices.isNotEmpty
        ? _preview.sampleRowSheetIndices.last + 1
        : firstDataRow;
    if (lastDataRow == excelRow && lastDataRow > firstDataRow) {
      lastDataRow--;
    }
    final suggestedColRange = '$colLtr$firstDataRow:$colLtr$lastDataRow';
    final rowLastCol = editing.col > 0
        ? ExcelService.indexToColumnLetter(editing.col - 1)
        : ExcelService.indexToColumnLetter(math.max(0, colCount - 1));
    final suggestedRowRange =
        editing.col > 0 ? 'A$excelRow:$rowLastCol$excelRow' : null;
    final colHeader = editing.col < _preview.headers.length &&
            _preview.headers[editing.col].trim().isNotEmpty
        ? _preview.headers[editing.col].trim()
        : 'Col $colLtr';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(AppTheme.s12, 6, AppTheme.s8, 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.42),
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Edit $colHeader (Row ${editing.displayRow + 1})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                tooltip: 'Expand editor',
                onPressed: _isBusy
                    ? null
                    : () => _editCellDialog(
                          rowIndex: editing.sheetRow,
                          colIndex: editing.col,
                          currentValue: _formulaBarCtrl.text,
                          title: 'Edit $colHeader (Row ${editing.displayRow + 1})',
                        ),
                icon: const Icon(Icons.open_in_full_rounded, size: 15),
              ),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                tooltip: 'Close edit bar',
                onPressed: _isBusy
                    ? null
                    : () {
                        _formulaBarFocus.unfocus();
                        setState(() {
                          _editingCell = null;
                          _showFormulaChips = false;
                        });
                      },
                icon: const Icon(Icons.close_rounded, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _isBusy
                    ? null
                    : () => _editCellDialog(
                          rowIndex: editing.sheetRow,
                          colIndex: editing.col,
                          currentValue: _formulaBarCtrl.text,
                          title: 'Edit $colHeader (Row ${editing.displayRow + 1})',
                        ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    cellRef,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _isBusy
                    ? null
                    : () => _editCellDialog(
                          rowIndex: editing.sheetRow,
                          colIndex: editing.col,
                          currentValue: _formulaBarCtrl.text,
                          title: 'Edit $colHeader (Row ${editing.displayRow + 1})',
                          initialFocusStyleSection: true,
                        ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Icon(
                    Icons.format_size_rounded,
                    size: 16,
                    color: scheme.primary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _isBusy
                    ? null
                    : () {
                        if (!isFormulaMode) {
                          _insertIntoFormulaBar('=', replaceAll: true);
                        } else {
                          setState(
                            () => _showFormulaChips = !_showFormulaChips,
                          );
                          _formulaBarFocus.requestFocus();
                        }
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: (isFormulaMode || _showFormulaChips)
                        ? AppTheme.accent.withValues(alpha: 0.16)
                        : scheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: (isFormulaMode || _showFormulaChips)
                          ? AppTheme.accent
                          : scheme.outlineVariant,
                    ),
                  ),
                  child: Text(
                    'fx',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      fontStyle: FontStyle.italic,
                      color: (isFormulaMode || _showFormulaChips)
                          ? AppTheme.accent
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _formulaBarCtrl,
                  focusNode: _formulaBarFocus,
                  enabled: !_isBusy,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _commitInlineEdit(
                    filteredRows: filteredRows,
                    filteredSheetRowIndices: filteredSheetRowIndices,
                    colCount: colCount,
                    moveRowDelta: 1,
                  ),
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    hintText: 'Value or =SUM($suggestedColRange)',
                    filled: true,
                    fillColor: scheme.surface,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                tooltip: 'Save cell',
                onPressed: _isBusy
                    ? null
                    : () => _commitInlineEdit(
                          filteredRows: filteredRows,
                          filteredSheetRowIndices: filteredSheetRowIndices,
                          colCount: colCount,
                        ),
                icon: const Icon(
                  Icons.check_rounded,
                  size: 20,
                  color: AppTheme.accent,
                ),
              ),
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                tooltip: 'Save & next row',
                onPressed: _isBusy
                    ? null
                    : () => _commitInlineEdit(
                          filteredRows: filteredRows,
                          filteredSheetRowIndices: filteredSheetRowIndices,
                          colCount: colCount,
                          moveRowDelta: 1,
                        ),
                icon: Icon(
                  Icons.arrow_downward_rounded,
                  size: 18,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
          if (_showFormulaChips || isFormulaMode) ...[
            const SizedBox(height: 6),
            SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  if (isFormulaMode) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.touch_app_rounded,
                            size: 12,
                            color: AppTheme.accent,
                          ),
                          SizedBox(width: 3),
                          Text(
                            'Tap cell = add ref',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  for (final op in const ['+', '-', '*', '/']) ...[
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        op,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: () => _insertIntoFormulaBar(op),
                    ),
                    const SizedBox(width: 5),
                  ],
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      '=SUM($suggestedColRange)',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    onPressed: () => _insertIntoFormulaBar(
                      '=SUM($suggestedColRange)',
                      replaceAll: true,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      '=AVERAGE($suggestedColRange)',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    onPressed: () => _insertIntoFormulaBar(
                      '=AVERAGE($suggestedColRange)',
                      replaceAll: true,
                    ),
                  ),
                  if (suggestedRowRange != null) ...[
                    const SizedBox(width: 6),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '=SUM($suggestedRowRange)',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () => _insertIntoFormulaBar(
                        '=SUM($suggestedRowRange)',
                        replaceAll: true,
                      ),
                    ),
                  ],
                  for (final fn in const [
                    '=SUM(',
                    '=AVERAGE(',
                    '=COUNT(',
                    '=MIN(',
                    '=MAX(',
                    '(',
                    ')',
                    '%',
                  ]) ...[
                    const SizedBox(width: 6),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(fn, style: const TextStyle(fontSize: 11.5)),
                      onPressed: () => _insertIntoFormulaBar(
                        fn,
                        replaceAll: fn.startsWith('=') && !isFormulaMode,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _switchTab(String tabName) async {
    setState(() => _isBusy = true);
    try {
      await ref
          .read(workspaceProvider.notifier)
          .loadWorkbookFromPath(_preview.filePath, preferredSheet: tabName);
      final updated = ref.read(workspaceProvider).excelPreview;
      if (mounted && updated != null) {
        setState(() {
          _preview = updated;
          _resetTransientEditorState(resetSort: true);
        });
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
    required int displayRowIdx,
    required int sheetRowIndex,
    required int colCount,
  }) async {
    final canEdit = _canEditSheet;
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
            if (colCount > 0)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.highlight_alt_rounded,
                  color: AppTheme.accent,
                ),
                title: const Text('Select Whole Row (Sum / Avg)'),
                subtitle: Text(
                  'A${sheetRowIndex + 1}:${ExcelService.indexToColumnLetter(colCount - 1)}${sheetRowIndex + 1}',
                ),
                onTap: () => Navigator.pop(ctx, 'select_row'),
              ),
            if (canEdit) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.copy_all_rounded, color: AppTheme.primary),
                title: const Text('Duplicate Row Below'),
                subtitle: const Text('Clone this row for quick repeat entry'),
                onTap: () => Navigator.pop(ctx, 'duplicate'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppTheme.danger,
                ),
                title: const Text('Delete Row'),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            ] else
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.lock_outline_rounded,
                  color: AppTheme.warning,
                ),
                title: const Text('Sheet is View Only / Restricted'),
                subtitle: Text(
                  _canManageSheetPolicy
                      ? 'Tap to enable Edit Access'
                      : 'Only Owner can allow editing',
                ),
                onTap: () => Navigator.pop(ctx, 'manage_access'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'manage_access') {
      await _enableEditAccessQuick();
      return;
    }
    if (action == 'select_row' && colCount > 0) {
      setState(() {
        _selectionMode = true;
        _selStart = (row: displayRowIdx, col: 0);
        _selEnd = (row: displayRowIdx, col: colCount - 1);
      });
      return;
    }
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
        setState(() {
          _preview = updated;
          _resetTransientEditorState();
        });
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
      if (mounted) {
        setState(() {
          _preview = updated;
          _resetTransientEditorState(resetSort: true);
        });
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

  Future<void> _showColumnActionsSheet(
    int colIndex, {
    int visibleRowCount = 0,
  }) async {
    final colCount = _preview.headers.length;
    final letter = ExcelService.indexToColumnLetter(colIndex);
    final rawHeader = colIndex < _preview.headers.length
        ? _preview.headers[colIndex].trim()
        : '';
    final label = rawHeader.isEmpty ? 'Col $letter' : '$letter • $rawHeader';
    final canEdit = _canEditSheet;
    final canDelete = canEdit && colCount > 1;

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
            if (visibleRowCount > 0)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.highlight_alt_rounded,
                  color: AppTheme.accent,
                ),
                title: const Text('Select Column (Sum / Avg)'),
                onTap: () => Navigator.pop(ctx, 'select_col'),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.sort_rounded),
              title: const Text('Sort Ascending (A → Z)'),
              onTap: () => Navigator.pop(ctx, 'sort_asc'),
            ),
            if (canEdit) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.edit_outlined, color: AppTheme.primary),
                title: const Text('Rename Column Header'),
                onTap: () => Navigator.pop(ctx, 'rename'),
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
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'select_col' && visibleRowCount > 0) {
      setState(() {
        _selectionMode = true;
        _selStart = (row: 0, col: colIndex);
        _selEnd = (row: visibleRowCount - 1, col: colIndex);
      });
    } else if (action == 'rename') {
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
        _resetTransientEditorState();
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
      if (mounted) {
        setState(() {
          _preview = updated;
          _resetTransientEditorState(resetSort: true);
        });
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

  Future<void> _editCellDialog({
    required int rowIndex,
    required int colIndex,
    required String currentValue,
    required String title,
    bool initialFocusStyleSection = false,
  }) async {
    if (!_canEditSheet) {
      await _showReadOnlyCellSheet(
        title: title,
        currentValue: currentValue,
      );
      return;
    }
    final firstDataRow = (_preview.headerRowIndex + 2);
    final lastDataRow = _preview.sampleRowSheetIndices.isNotEmpty
        ? _preview.sampleRowSheetIndices.last + 1
        : firstDataRow;
    final colLtr = ExcelService.indexToColumnLetter(colIndex);
    final suggestedColRange = '$colLtr$firstDataRow:$colLtr$lastDataRow';
    final thisExcelRow = rowIndex + 1;
    final rowLastCol = colIndex > 0
        ? ExcelService.indexToColumnLetter(colIndex - 1)
        : ExcelService.indexToColumnLetter(
            math.max(0, _preview.headers.length - 1),
          );
    final suggestedRowRange = 'A$thisExcelRow:$rowLastCol$thisExcelRow';

    final sheetFmt = ref.read(appSettingsProvider).excelFormatting;
    final isHeaderRow = rowIndex == _preview.headerRowIndex;
    final existingStyle =
        _preview.cellStyles[ExcelCellStyleInfo.keyFor(rowIndex, colIndex)];
    final initialFontFamily = existingStyle?.fontFamily ?? sheetFmt.fontFamily;
    final initialFontSize = existingStyle?.fontSize ??
        (isHeaderRow ? sheetFmt.headerFontSize : sheetFmt.dataFontSize);
    final initialBold = existingStyle?.bold ?? isHeaderRow;
    final initialItalic = existingStyle?.italic ?? false;
    final initialUnderline = existingStyle?.underline ?? false;
    final initialColorHex = existingStyle?.fontColorHex;

    final outcome = await showMobileBottomSheet<_CellEditStyleOutcome>(
      context: context,
      builder: (_) => _EditCellSheet(
        title: title,
        initialValue: currentValue,
        cellRef: '$colLtr$thisExcelRow',
        suggestedColRange: suggestedColRange,
        suggestedRowRange: colIndex > 0 ? suggestedRowRange : null,
        initialFontFamily: initialFontFamily,
        initialFontSize: initialFontSize,
        initialBold: initialBold,
        initialItalic: initialItalic,
        initialUnderline: initialUnderline,
        initialFontColorHex: initialColorHex,
        initialFocusStyleSection: initialFocusStyleSection,
      ),
    );
    if (outcome == null || !mounted) return;

    final trimmedText = outcome.text.trim();
    final textChanged = trimmedText != currentValue.trim();
    final styleChanged = outcome.fontFamily != initialFontFamily ||
        outcome.fontSize != initialFontSize ||
        outcome.bold != initialBold ||
        outcome.italic != initialItalic ||
        outcome.underline != initialUnderline ||
        outcome.fontColorHex != initialColorHex ||
        outcome.clearFontColor ||
        outcome.applyToWholeColumn;

    if (!textChanged && !styleChanged) return;

    HapticFeedback.lightImpact();
    setState(() => _isBusy = true);
    try {
      var latest = _preview;
      final notifier = ref.read(workspaceProvider.notifier);
      if (textChanged) {
        latest = await notifier.updateWorkbookCellAndSync(
          rowIndex: rowIndex,
          colIndex: colIndex,
          newValue: trimmedText,
          sheetName: _preview.activeSheet,
        );
      }
      if (styleChanged) {
        final targetCells = outcome.applyToWholeColumn
            ? <({int rowIndex, int colIndex})>[
                for (final sr in latest.sampleRowSheetIndices)
                  (rowIndex: sr, colIndex: colIndex),
              ]
            : <({int rowIndex, int colIndex})>[
                (rowIndex: rowIndex, colIndex: colIndex),
              ];
        if (targetCells.isNotEmpty) {
          latest = await notifier.updateWorkbookCellsStyle(
            cells: targetCells,
            sheetName: latest.activeSheet,
            fontFamily: outcome.fontFamily,
            fontSize: outcome.fontSize,
            bold: outcome.bold,
            italic: outcome.italic,
            underline: outcome.underline,
            fontColorHex: outcome.fontColorHex,
            clearFontColor: outcome.clearFontColor,
          );
        }
      }
      if (mounted) {
        setState(() {
          _preview = latest;
          if (_editingCell != null &&
              _editingCell!.sheetRow == rowIndex &&
              _editingCell!.col == colIndex) {
            _formulaBarCtrl.text = trimmedText;
            _editingCell = (
              sheetRow: rowIndex,
              col: colIndex,
              displayRow: _editingCell!.displayRow,
              originalVal: trimmedText,
            );
          }
        });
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

  Future<void> _showSelectedCellsStyleSheet({
    required ({int minR, int maxR, int minC, int maxC}) bounds,
    required List<int> filteredSheetRowIndices,
    required List<List<String>> filteredRows,
    required String rangeLabel,
  }) async {
    if (!_canEditSheet) {
      await _enableEditAccessQuick();
      return;
    }
    final targetCoords = <({int rowIndex, int colIndex})>[];
    for (var r = bounds.minR; r <= bounds.maxR; r++) {
      if (r < 0 || r >= filteredSheetRowIndices.length) continue;
      final sheetR = filteredSheetRowIndices[r];
      for (var c = bounds.minC; c <= bounds.maxC; c++) {
        targetCoords.add((rowIndex: sheetR, colIndex: c));
      }
    }
    if (targetCoords.isEmpty) return;

    if (targetCoords.length == 1) {
      final r = bounds.minR;
      final c = bounds.minC;
      final sheetRowIdx = filteredSheetRowIndices[r];
      final origIdx = _preview.sampleRowSheetIndices.indexOf(sheetRowIdx);
      final rawVal = (origIdx >= 0 &&
              origIdx < _preview.sampleRows.length &&
              c < _preview.sampleRows[origIdx].length)
          ? _preview.sampleRows[origIdx][c]
          : (c < filteredRows[r].length ? filteredRows[r][c] : '');
      final colHeader = c < _preview.headers.length &&
              _preview.headers[c].trim().isNotEmpty
          ? _preview.headers[c].trim()
          : 'Col ${ExcelService.indexToColumnLetter(c)}';
      await _editCellDialog(
        rowIndex: sheetRowIdx,
        colIndex: c,
        currentValue: rawVal,
        title: 'Edit $colHeader (Row ${r + 1})',
        initialFocusStyleSection: true,
      );
      return;
    }

    final firstCoord = targetCoords.first;
    final sheetFmt = ref.read(appSettingsProvider).excelFormatting;
    final firstStyle = _preview.cellStyles[
        ExcelCellStyleInfo.keyFor(firstCoord.rowIndex, firstCoord.colIndex)];
    final sampleText = (bounds.minR < filteredRows.length &&
            bounds.minC < filteredRows[bounds.minR].length)
        ? filteredRows[bounds.minR][bounds.minC]
        : 'Selected Cells ($rangeLabel)';

    final outcome = await showMobileBottomSheet<_CellRangeStyleOutcome>(
      context: context,
      builder: (_) => _CellRangeStyleSheet(
        rangeLabel: rangeLabel,
        cellCount: targetCoords.length,
        samplePreviewText:
            sampleText.trim().isEmpty ? 'Sample Text 123' : sampleText.trim(),
        initialFontFamily: firstStyle?.fontFamily ?? sheetFmt.fontFamily,
        initialFontSize: firstStyle?.fontSize ?? sheetFmt.dataFontSize,
        initialBold: firstStyle?.bold ?? false,
        initialItalic: firstStyle?.italic ?? false,
        initialUnderline: firstStyle?.underline ?? false,
        initialFontColorHex: firstStyle?.fontColorHex,
      ),
    );
    if (outcome == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      final notifier = ref.read(workspaceProvider.notifier);
      var latest = _preview;
      if (outcome.findText.isNotEmpty) {
        for (final coord in targetCoords) {
          final origIdx = latest.sampleRowSheetIndices.indexOf(coord.rowIndex);
          final cur = (origIdx >= 0 &&
                  origIdx < latest.sampleRows.length &&
                  coord.colIndex < latest.sampleRows[origIdx].length)
              ? latest.sampleRows[origIdx][coord.colIndex]
              : '';
          if (cur.contains(outcome.findText)) {
            latest = await notifier.updateWorkbookCellAndSync(
              rowIndex: coord.rowIndex,
              colIndex: coord.colIndex,
              newValue: cur.replaceAll(outcome.findText, outcome.replaceText),
              sheetName: latest.activeSheet,
            );
          }
        }
      }
      latest = await notifier.updateWorkbookCellsStyle(
        cells: targetCoords,
        sheetName: latest.activeSheet,
        fontFamily: outcome.fontFamily,
        fontSize: outcome.fontSize,
        bold: outcome.bold,
        italic: outcome.italic,
        underline: outcome.underline,
        fontColorHex: outcome.fontColorHex,
        clearFontColor: outcome.clearFontColor,
        resetToSheetDefault: outcome.resetToDefault,
      );
      if (mounted) {
        setState(() => _preview = latest);
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text(
              outcome.resetToDefault
                  ? 'Reset ${targetCoords.length} selected cells to sheet default.'
                  : 'Updated Text Size (${outcome.fontSize}pt), ${outcome.fontFamily} on ${targetCoords.length} selected cells.',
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

  Future<void> _showQuickTextSizeSheet({
    ({int minR, int maxR, int minC, int maxC})? selBounds,
    List<int>? filteredSheetRowIndices,
  }) async {
    final hasSelection =
        selBounds != null && filteredSheetRowIndices != null && _canEditSheet;
    final fmt = ref.read(appSettingsProvider).excelFormatting;
    var applyOnlySelected = hasSelection;
    var textSize = fmt.dataFontSize;
    var headerSize = fmt.headerFontSize;
    var linkHeaderAndBody = fmt.headerFontSize == fmt.dataFontSize;
    var selectedFont = fmt.fontFamily;
    if (hasSelection) {
      final firstSheetRow = filteredSheetRowIndices[selBounds.minR];
      final st = _preview.cellStyles[
          ExcelCellStyleInfo.keyFor(firstSheetRow, selBounds.minC)];
      if (st?.fontSize != null) textSize = st!.fontSize!;
      if (st?.fontFamily != null) selectedFont = st!.fontFamily!;
    }
    var busy = false;
    final customSizeCtrl = TextEditingController(text: '$textSize');

    final applied = await showMobileBottomSheet<ExcelWorkbookPreview?>(
      context: context,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final scheme = Theme.of(sCtx).colorScheme;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sCtx).height * 0.85,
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
                      const Icon(Icons.format_size_rounded,
                          color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Text Size & Font',
                          style: Theme.of(sCtx).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed:
                            busy ? null : () => Navigator.pop(sCtx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  if (hasSelection) ...[
                    const SizedBox(height: 6),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(
                          value: true,
                          label: Text('Selected Cells'),
                          icon: Icon(Icons.select_all_rounded, size: 16),
                        ),
                        ButtonSegment(
                          value: false,
                          label: Text('Whole Sheet'),
                          icon: Icon(Icons.grid_on_rounded, size: 16),
                        ),
                      ],
                      selected: {applyOnlySelected},
                      onSelectionChanged: busy
                          ? null
                          : (s) => setS(() => applyOnlySelected = s.first),
                    ),
                  ],
                  const SizedBox(height: 10),
                  // Live text preview banner
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Preview ($selectedFont • ${textSize}pt)',
                          style: Theme.of(sCtx).textTheme.labelSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Smart Excel ABC abc 12,345.00 ₹',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.excelTextStyleFor(
                            selectedFont,
                            fontSize: (textSize * 1.15).clamp(9.0, 56.0),
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Text Size ($textSize pt)',
                          style: Theme.of(sCtx).textTheme.titleSmall,
                        ),
                      ),
                      IconButton.outlined(
                        visualDensity: VisualDensity.compact,
                        onPressed: (busy || textSize <= 6)
                            ? null
                            : () => setS(() {
                                  textSize--;
                                  customSizeCtrl.text = '$textSize';
                                  if (linkHeaderAndBody) headerSize = textSize;
                                }),
                        icon: const Icon(Icons.remove_rounded, size: 18),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 58,
                        child: TextField(
                          controller: customSizeCtrl,
                          enabled: !busy,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 8,
                            ),
                          ),
                          onChanged: (v) {
                            final parsed = int.tryParse(v.trim());
                            if (parsed != null && parsed >= 6 && parsed <= 72) {
                              setS(() {
                                textSize = parsed;
                                if (linkHeaderAndBody) headerSize = parsed;
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.outlined(
                        visualDensity: VisualDensity.compact,
                        onPressed: (busy || textSize >= 72)
                            ? null
                            : () => setS(() {
                                  textSize++;
                                  customSizeCtrl.text = '$textSize';
                                  if (linkHeaderAndBody) headerSize = textSize;
                                }),
                        icon: const Icon(Icons.add_rounded, size: 18),
                      ),
                    ],
                  ),
                  Slider(
                    value: textSize.clamp(6, 48).toDouble(),
                    min: 6,
                    max: 48,
                    divisions: 42,
                    label: '$textSize pt',
                    onChanged: busy
                        ? null
                        : (v) => setS(() {
                              textSize = v.round();
                              customSizeCtrl.text = '$textSize';
                              if (linkHeaderAndBody) headerSize = textSize;
                            }),
                  ),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final sz in ExcelFormattingOptions.fontSizePresets) ...[
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: Text('$sz'),
                            selected: textSize == sz,
                            onSelected: busy
                                ? null
                                : (_) => setS(() {
                                      textSize = sz;
                                      customSizeCtrl.text = '$sz';
                                      if (linkHeaderAndBody) headerSize = sz;
                                    }),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  if (!applyOnlySelected) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Same size for Header & Body'),
                      value: linkHeaderAndBody,
                      onChanged: busy
                          ? null
                          : (v) => setS(() {
                                linkHeaderAndBody = v;
                                if (v) headerSize = textSize;
                              }),
                    ),
                    if (!linkHeaderAndBody) ...[
                      Text(
                        'Header Text Size: $headerSize pt',
                        style: Theme.of(sCtx).textTheme.bodySmall,
                      ),
                      Slider(
                        value: headerSize.clamp(8, 48).toDouble(),
                        min: 8,
                        max: 48,
                        divisions: 40,
                        label: '$headerSize pt',
                        onChanged: busy
                            ? null
                            : (v) => setS(() => headerSize = v.round()),
                      ),
                    ],
                  ],
                  const SizedBox(height: 10),
                  Text(
                    'All Fonts (${ExcelFormattingOptions.fontPresets.length})',
                    style: Theme.of(sCtx).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final f in ExcelFormattingOptions.fontPresets)
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            f,
                            style: AppTheme.excelTextStyleFor(f, fontSize: 12.5),
                          ),
                          selected: selectedFont == f,
                          onSelected: busy
                              ? null
                              : (_) => setS(() => selectedFont = f),
                        ),
                    ],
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
                                ExcelWorkbookPreview? out;
                                final notifier =
                                    ref.read(workspaceProvider.notifier);
                                if (applyOnlySelected &&
                                    selBounds != null &&
                                    filteredSheetRowIndices != null) {
                                  final coords =
                                      <({int rowIndex, int colIndex})>[];
                                  for (var r = selBounds.minR;
                                      r <= selBounds.maxR;
                                      r++) {
                                    if (r < 0 ||
                                        r >= filteredSheetRowIndices.length) {
                                      continue;
                                    }
                                    final sr = filteredSheetRowIndices[r];
                                    for (var c = selBounds.minC;
                                        c <= selBounds.maxC;
                                        c++) {
                                      coords.add((rowIndex: sr, colIndex: c));
                                    }
                                  }
                                  out = await notifier.updateWorkbookCellsStyle(
                                    cells: coords,
                                    sheetName: _preview.activeSheet,
                                    fontFamily: selectedFont,
                                    fontSize: textSize,
                                  );
                                } else {
                                  out = await notifier.updateExcelFormatting(
                                    fmt.copyWith(
                                      fontFamily: selectedFont,
                                      dataFontSize: textSize,
                                      headerFontSize: linkHeaderAndBody
                                          ? textSize
                                          : headerSize,
                                    ),
                                    applyToActiveWorkbook: true,
                                  );
                                }
                                if (sCtx.mounted) Navigator.pop(sCtx, out);
                              } catch (e) {
                                setS(() => busy = false);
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
                      icon: const Icon(Icons.check_rounded),
                      label: Text(
                        busy
                            ? 'Applying...'
                            : (applyOnlySelected
                                ? 'Apply to Selected Cells'
                                : 'Apply to Sheet'),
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
    customSizeCtrl.dispose();
    if (applied != null && mounted) {
      setState(() => _preview = applied);
    }
  }

  Future<void> _addRowDialog() async {
    if (!_canEditSheet) {
      await _enableEditAccessQuick();
      return;
    }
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

  Future<void> _renameWorkbookTitleDialog() async {
    if (!_canEditSheet) {
      await _enableEditAccessQuick();
      return;
    }
    final currentTitle = ExcelService.cleanDisplayTitle(_preview.fileName);
    final nextName = await showEditTitleDialog(
      context,
      dialogTitle: 'Edit Excel Title',
      fieldLabel: 'Excel Title',
      initialText: currentTitle.isEmpty ? _preview.fileName : currentTitle,
    );
    if (nextName == null || nextName.trim().isEmpty || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      final refreshed = await ref
          .read(workspaceProvider.notifier)
          .renameActiveWorkbookTitle(nextName.trim());
      if (mounted) {
        if (refreshed != null) {
          setState(() => _preview = refreshed);
        }
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text('Renamed to "${nextName.trim()}"'),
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
        final ws = ref.read(workspaceProvider);
        final user = ref.read(authProvider).user;
        final policy = ws.activeSheetPolicy;
        final canEdit = ws.canEditFor(user);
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
                if (canEdit)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.drive_file_rename_outline,
                      color: AppTheme.primary,
                    ),
                    title: const Text('Edit Excel Title (Rename)'),
                    subtitle: Text(
                      ExcelService.cleanDisplayTitle(_preview.fileName),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => runTool(drawerCtx, _renameWorkbookTitleDialog),
                  ),
                if (policy != null) ...[
                  const SizedBox(height: 2),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      switch (policy.accessMode) {
                        SheetAccessMode.edit => Icons.lock_open_rounded,
                        SheetAccessMode.viewOnly => Icons.visibility_outlined,
                        SheetAccessMode.restricted => Icons.lock_outline_rounded,
                      },
                      color: canEdit ? AppTheme.accent : AppTheme.warning,
                    ),
                    title: Text('Sheet Access: ${policy.accessMode.label}'),
                    subtitle: Text(
                      canEdit
                          ? 'Owner: ${policy.ownerName} • Change permissions'
                          : policy.editDeniedReason(
                              user,
                              activeGoogleEmail: ws.googleAccount?.email,
                            ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => runTool(
                      drawerCtx,
                      () => showSheetAccessDialog(parentCtx, ref),
                    ),
                  ),
                ],
                if (colCount > 0 && canEdit) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => runTool(
                            drawerCtx,
                            () => showExcelChartsSheet(
                              parentCtx,
                              preview: _preview,
                            ),
                          ),
                          icon: const Icon(Icons.bar_chart_rounded, size: 17),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Charts', maxLines: 1),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => runTool(drawerCtx, () async {
                            await showSheetCopilotModal(
                              parentCtx,
                              preview: _preview,
                              onApplyFilter: (q) => setState(() {
                                _showSearchAndStats = true;
                                _searchCtrl.text = q;
                                _activeSearchMatchIdx = 0;
                                _lastAutoScrolledKey = null;
                              }),
                              onApplySort: (col, asc) => setState(() {
                                _showSearchAndStats = true;
                                _sortCol = col;
                                _sortOrder = asc
                                    ? PreviewSortOrder.asc
                                    : PreviewSortOrder.desc;
                              }),
                            );
                            final latest =
                                ref.read(workspaceProvider).excelPreview;
                            if (mounted && latest != null) {
                              setState(() => _preview = latest);
                            }
                          }),
                          icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('AI Chat', maxLines: 1),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  'Style & Columns',
                  style: Theme.of(drawerCtx).textTheme.labelLarge,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Excel Font & Header Style'),
                  subtitle: Text(
                    '${fmt.fontFamily} • ${fmt.borderMode.label} • ${fmt.plainWhite ? 'Normal White' : 'Colored Header'}',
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
                  if (canEdit)
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.tab_rounded, size: 16),
                          label: const Text('Add New Tab'),
                          onPressed: () => runTool(drawerCtx, _addNewTabDialog),
                        ),
                        if (colCount > 0)
                          ActionChip(
                            avatar: const Icon(Icons.view_column_outlined, size: 16),
                            label: const Text('Add New Column'),
                            onPressed: () => runTool(drawerCtx, _addColumnDialog),
                          ),
                        if (colCount > 1)
                          ActionChip(
                            avatar: const Icon(
                              Icons.delete_sweep_outlined,
                              size: 16,
                              color: AppTheme.danger,
                            ),
                            label: const Text('Delete Column'),
                            onPressed: () => runTool(
                              drawerCtx,
                              _deleteColumnPickerDialog,
                            ),
                          ),
                      ],
                    ),
                  if (colCount > 0) ...[
                    const SizedBox(height: 4),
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
                    if (canEdit) ...[
                      const Divider(height: 16),
                      Text(
                        'Formulas & Cleanup',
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
                        leading: const Icon(Icons.find_replace_rounded),
                        title: const Text('Fill / Find & Replace'),
                        onTap: () => runTool(drawerCtx, () async {
                          final res = await showBulkFillAndReplaceSheet(
                            parentCtx,
                            ref,
                            _preview,
                            initialAction: BulkColumnAction.findAndReplace,
                            initialFindText: _searchCtrl.text,
                            onHighlightMatches: (q) => setState(() {
                              _showSearchAndStats = true;
                              _highlightOnlySearch = true;
                              _searchCtrl.text = q;
                              _activeSearchMatchIdx = 0;
                              _lastAutoScrolledKey = null;
                            }),
                          );
                          if (res == null || !mounted) return;
                          setState(() => _preview = res.preview);
                          messenger.showSnackBar(
                            SnackBar(
                              backgroundColor: AppTheme.accent,
                              content:
                                  Text('Updated ${res.affectedCells} cells.'),
                            ),
                          );
                        }),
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
                    ] else if (colCount > 0) ...[
                      const Divider(height: 16),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.bar_chart_rounded,
                          color: AppTheme.primary,
                        ),
                        title: const Text('Charts & Insights'),
                        onTap: () => runTool(
                          drawerCtx,
                          () => showExcelChartsSheet(
                            parentCtx,
                            preview: _preview,
                          ),
                        ),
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
                  if (canEdit) ...[
                    const Divider(height: 16),
                    Text(
                      'Import, Voice & Data Tools',
                      style: Theme.of(drawerCtx).textTheme.labelLarge,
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
    final authUser = ref.watch(authProvider).user;
    final policy = ws.activeSheetPolicy;
    final canEditSheet = ws.canEditFor(authUser);
    final canManagePolicy = ws.canManagePolicyFor(authUser);
    final fmt = ref.watch(
      appSettingsProvider.select((s) => s.excelFormatting),
    );
    final googleCfg = ws.googleExcelConfig;
    final isDriveLinked =
        googleCfg != null && googleCfg.localMirrorPath == _preview.filePath;
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    final rawHeaderBg = fmt.plainWhite
        ? scheme.surface
        : parseExcelHexColor(fmt.headerBgHex, scheme.primary);
    final headerBgColor = (!fmt.plainWhite &&
            isDarkTheme &&
            ThemeData.estimateBrightnessForColor(rawHeaderBg) == Brightness.light)
        ? (Color.lerp(scheme.surfaceContainerHigh, rawHeaderBg, 0.28) ??
            scheme.surfaceContainerHigh)
        : rawHeaderBg;
    final headerFgColor = fmt.plainWhite
        ? scheme.onSurface
        : AppTheme.contrastInkOn(headerBgColor);
    final rawStripeColor = parseExcelHexColor(
      fmt.stripeBgHex,
      scheme.surfaceContainerHighest.withValues(alpha: 0.22),
    );
    final customStripeColor = (fmt.plainWhite || !fmt.zebraStripes)
        ? scheme.surface
        : (isDarkTheme &&
                ThemeData.estimateBrightnessForColor(rawStripeColor) ==
                    Brightness.light)
            ? scheme.surfaceContainerHigh.withValues(alpha: 0.42)
            : rawStripeColor;
    final resolvedBg = parseExcelHexColor(
      fmt.borderColorHex,
      scheme.outlineVariant.withValues(alpha: 0.65),
    );
    final customBorderColor = isDarkTheme
        ? (Color.lerp(scheme.outlineVariant, resolvedBg, 0.45) ??
            scheme.outlineVariant)
        : resolvedBg;
    final colCount = _preview.headers.isNotEmpty
        ? _preview.headers.length
        : (_preview.sampleRows.isNotEmpty ? _preview.sampleRows.first.length : 0);
    final autoSvc = ref.read(excelAutomationServiceProvider);
    final excelSvc = ref.read(excelServiceProvider);
    _ensureSheetAnalysisCache(autoSvc);
    final evaluatedRows = _cachedEvaluatedRows;
    final numericStats = _cachedNumericStats;
    final audit = _cachedAudit!;
    final filtered = autoSvc.filterAndSortPreviewRows(
      _preview,
      searchQuery: _highlightOnlySearch ? '' : _searchCtrl.text,
      sortColumnIndex: _sortCol,
      sortOrder: _sortOrder,
      onlyFlaggedRowIndices: _onlyIssues ? audit.flaggedRowIndices : null,
      overrideDisplayRows: evaluatedRows,
    );

    final searchQ = _searchCtrl.text.trim().toLowerCase();
    final searchMatches = <({int r, int c})>[];
    if (searchQ.isNotEmpty) {
      for (var r = 0; r < filtered.rows.length; r++) {
        for (var c = 0; c < colCount; c++) {
          final cellText = c < filtered.rows[r].length ? filtered.rows[r][c] : '';
          if (cellText.toLowerCase().contains(searchQ)) {
            searchMatches.add((r: r, c: c));
          }
        }
      }
    }
    final activeMatchIdx = searchMatches.isEmpty
        ? 0
        : _activeSearchMatchIdx.clamp(0, searchMatches.length - 1);
    final activeMatchCell =
        searchMatches.isEmpty ? null : searchMatches[activeMatchIdx];

    final selBounds = _normalizedSelection(filtered.rows.length, colCount);
    final selectedNumbers = <double>[];
    var selectedNonEmpty = 0;
    var selectedTotalCells = 0;
    if (selBounds != null) {
      for (var r = selBounds.minR; r <= selBounds.maxR; r++) {
        for (var c = selBounds.minC; c <= selBounds.maxC; c++) {
          selectedTotalCells++;
          final rawCell = c < filtered.rows[r].length ? filtered.rows[r][c].trim() : '';
          if (rawCell.isNotEmpty) {
            selectedNonEmpty++;
            final parsed = ExcelAutomationService.tryParseFlexibleNumber(rawCell);
            if (parsed != null && parsed.isFinite) {
              selectedNumbers.add(parsed);
            }
          }
        }
      }
    }
    final selSum = selectedNumbers.fold<double>(0, (a, b) => a + b);
    final selAvg =
        selectedNumbers.isEmpty ? 0.0 : selSum / selectedNumbers.length;
    final selRangeLabel =
        selBounds == null ? '' : _rangeA1Label(selBounds, filtered.sheetRowIndices);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        titleSpacing: 0,
        title: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: (_isBusy || !canEditSheet) ? null : _renameWorkbookTitleDialog,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _preview.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                    if (canEditSheet) ...[
                      const SizedBox(width: 4),
                      Icon(
                        Icons.edit_outlined,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
                Text(
                  '${_preview.activeSheet} • ${_preview.totalDataRows} rows • $colCount cols${isDriveLinked ? ' • Drive Synced' : ''}${policy != null && policy.accessMode != SheetAccessMode.edit ? ' • ${policy.accessMode.label}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (colCount > 0) ...[
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 38),
              tooltip: 'Text Size & Font',
              onPressed: _isBusy
                  ? null
                  : () => _showQuickTextSizeSheet(
                        selBounds: selBounds,
                        filteredSheetRowIndices: filtered.sheetRowIndices,
                      ),
              icon: const Icon(Icons.format_size_rounded, size: 20),
            ),
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 38),
              tooltip: _selectionMode
                  ? 'Exit Range Selection'
                  : 'Select Cells, Rows & Sum',
              onPressed: _isBusy
                  ? null
                  : () => setState(() {
                        _selectionMode = !_selectionMode;
                        if (_selectionMode) {
                          _showSearchAndStats = false;
                        } else {
                          _clearSelection();
                        }
                      }),
              icon: Icon(
                Icons.highlight_alt_rounded,
                size: 20,
                color: _selectionMode ? AppTheme.accent : null,
              ),
            ),
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 38),
              tooltip: _showSearchAndStats
                  ? 'Hide search & totals'
                  : 'Search, highlight & totals',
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
          ],
        ],
      ),
      body: Column(
        children: [
          if (policy != null && !canEditSheet)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s16,
                vertical: 7,
              ),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.14),
                border: Border(
                  bottom: BorderSide(
                    color: AppTheme.warning.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    policy.accessMode == SheetAccessMode.viewOnly
                        ? Icons.visibility_outlined
                        : Icons.lock_outline_rounded,
                    size: 18,
                    color: AppTheme.warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${policy.accessMode.label} • Owner: ${policy.ownerName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    onPressed: _isBusy ? null : _enableEditAccessQuick,
                    child: Text(
                      canManagePolicy ? 'Enable Edit' : 'Access Info',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          if (_preview.sheetNames.isNotEmpty ||
              excelSvc.canUndo ||
              excelSvc.canRedo)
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
              child: Row(
                children: [
                  Expanded(
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _preview.sheetNames.length + 1,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        if (idx == _preview.sheetNames.length) {
                          if (!canEditSheet) return const SizedBox.shrink();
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
                            onSelected:
                                _isBusy ? null : (_) => _switchTab(tab),
                          ),
                        );
                      },
                    ),
                  ),
                  if (excelSvc.canUndo)
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints.tightFor(width: 34, height: 34),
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
                                  setState(() {
                                    _preview = u;
                                    _resetTransientEditorState();
                                  });
                                }
                              } finally {
                                if (mounted) setState(() => _isBusy = false);
                              }
                            },
                      icon: const Icon(Icons.undo_rounded, size: 19),
                    ),
                  if (excelSvc.canRedo)
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints.tightFor(width: 34, height: 34),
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
                                  setState(() {
                                    _preview = u;
                                    _resetTransientEditorState();
                                  });
                                }
                              } finally {
                                if (mounted) setState(() => _isBusy = false);
                              }
                            },
                      icon: const Icon(Icons.redo_rounded, size: 19),
                    ),
                ],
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
                          onChanged: (_) => setState(() {
                            _activeSearchMatchIdx = 0;
                            _lastAutoScrolledKey = null;
                          }),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Find & highlight cell...',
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
                                      setState(() {
                                        _activeSearchMatchIdx = 0;
                                        _lastAutoScrolledKey = null;
                                      });
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                      if (searchQ.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: searchMatches.isNotEmpty
                                ? Colors.amber.withValues(alpha: 0.25)
                                : scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            searchMatches.isEmpty
                                ? '0'
                                : '${activeMatchIdx + 1}/${searchMatches.length}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 30,
                            height: 30,
                          ),
                          tooltip: 'Previous match',
                          onPressed: searchMatches.length <= 1
                              ? null
                              : () => setState(() {
                                    _activeSearchMatchIdx =
                                        (activeMatchIdx - 1 +
                                                searchMatches.length) %
                                            searchMatches.length;
                                    _lastAutoScrolledKey = null;
                                  }),
                          icon: const Icon(
                            Icons.keyboard_arrow_up_rounded,
                            size: 20,
                          ),
                        ),
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 30,
                            height: 30,
                          ),
                          tooltip: 'Next match',
                          onPressed: searchMatches.length <= 1
                              ? null
                              : () => setState(() {
                                    _activeSearchMatchIdx =
                                        (activeMatchIdx + 1) %
                                            searchMatches.length;
                                    _lastAutoScrolledKey = null;
                                  }),
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 20,
                          ),
                        ),
                      ],
                      const SizedBox(width: 4),
                      IconButton.filledTonal(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 36,
                        ),
                        tooltip: 'Find & Replace',
                        onPressed: _isBusy
                            ? null
                            : () async {
                                final messenger = ScaffoldMessenger.of(context);
                                final res = await showBulkFillAndReplaceSheet(
                                  context,
                                  ref,
                                  _preview,
                                  initialAction:
                                      BulkColumnAction.findAndReplace,
                                  initialFindText: _searchCtrl.text,
                                  onHighlightMatches: (q) => setState(() {
                                    _showSearchAndStats = true;
                                    _highlightOnlySearch = true;
                                    _searchCtrl.text = q;
                                    _activeSearchMatchIdx = 0;
                                    _lastAutoScrolledKey = null;
                                  }),
                                );
                                if (res == null || !mounted) return;
                                setState(() => _preview = res.preview);
                                messenger.showSnackBar(
                                  SnackBar(
                                    backgroundColor: AppTheme.accent,
                                    content: Text(
                                      'Replaced ${res.affectedCells} cells.',
                                    ),
                                  ),
                                );
                              },
                        icon: const Icon(Icons.find_replace_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        Center(
                          child: ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: const Text('Highlight Cells'),
                            selected: _highlightOnlySearch,
                            onSelected: (_) => setState(() {
                              _highlightOnlySearch = true;
                              _activeSearchMatchIdx = 0;
                              _lastAutoScrolledKey = null;
                            }),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Center(
                          child: ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: const Text('Filter Rows'),
                            selected: !_highlightOnlySearch,
                            onSelected: (_) => setState(() {
                              _highlightOnlySearch = false;
                              _activeSearchMatchIdx = 0;
                              _lastAutoScrolledKey = null;
                            }),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Center(
                          child: ActionChip(
                            visualDensity: VisualDensity.compact,
                            avatar: Icon(
                              _sortOrder == PreviewSortOrder.desc
                                  ? Icons.arrow_downward_rounded
                                  : Icons.sort_rounded,
                              size: 15,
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
                                  PreviewSortOrder.original =>
                                    PreviewSortOrder.asc,
                                  PreviewSortOrder.asc => PreviewSortOrder.desc,
                                  PreviewSortOrder.desc =>
                                    PreviewSortOrder.original,
                                };
                              });
                            },
                          ),
                        ),
                        if (audit.totalIssues > 0) ...[
                          const SizedBox(width: 6),
                          Center(
                            child: FilterChip(
                              visualDensity: VisualDensity.compact,
                              selected: _onlyIssues,
                              label: Text(
                                'Issues (${audit.flaggedRowIndices.length})',
                              ),
                              onSelected: (v) =>
                                  setState(() => _onlyIssues = v),
                            ),
                          ),
                        ],
                        for (final st in numericStats) ...[
                          const SizedBox(width: 6),
                          Center(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: _isBusy
                                  ? null
                                  : () async {
                                      final updated =
                                          await showFormulaToolsSheet(
                                        context,
                                        ref,
                                        _preview,
                                      );
                                      if (updated != null && mounted) {
                                        setState(() => _preview = updated);
                                      }
                                    },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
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
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (colCount > 0 && _editingCell != null)
            _buildInlineFormulaBar(
              context,
              scheme: scheme,
              filteredRows: filtered.rows,
              filteredSheetRowIndices: filtered.sheetRowIndices,
              colCount: colCount,
            ),
          if (_isBusy) const LinearProgressIndicator(minHeight: 2.5),
          Expanded(
            child: colCount == 0
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.view_column_outlined,
                            size: 38,
                            color: scheme.primary.withValues(alpha: 0.65),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'This worksheet tab is currently empty.',
                            style: Theme.of(context).textTheme.titleSmall,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            onPressed: _isBusy ? null : _addColumnDialog,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add First Column'),
                          ),
                        ],
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, tableBox) {
                      final headerFontPx =
                          (fmt.headerFontSize * 1.15).clamp(9.0, 60.0);
                      final dataFontPx =
                          (fmt.dataFontSize * 1.15).clamp(9.0, 60.0);
                      const rowNumWidth = 44.0;
                      final availDataW =
                          math.max(120.0, tableBox.maxWidth - rowNumWidth);
                      final baseScale =
                          (math.max(headerFontPx, dataFontPx) / 13.0)
                              .clamp(0.85, 2.2);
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
                        return (maxLen * 8.4 * baseScale + 28)
                            .clamp(92.0, 280.0);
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

                      var maxHeaderFontPx = headerFontPx;
                      for (var c = 0; c < colCount; c++) {
                        final hSt = _preview.cellStyles[
                            ExcelCellStyleInfo.keyFor(
                                _preview.headerRowIndex, c)];
                        if (hSt?.fontSize != null) {
                          final px = (hSt!.fontSize! * 1.15).clamp(9.0, 60.0);
                          if (px > maxHeaderFontPx) maxHeaderFontPx = px;
                        }
                      }
                      final headerHeight =
                          (maxHeaderFontPx * 1.65 + 22).clamp(46.0, 112.0);
                      final rowHeights = List<double>.generate(
                        filtered.rows.length,
                        (r) {
                          final sheetRowIdx = filtered.sheetRowIndices[r];
                          var maxLines = 1;
                          var rowMaxPx = dataFontPx;
                          for (var c = 0; c < colCount; c++) {
                            final cSt = _preview.cellStyles[
                                ExcelCellStyleInfo.keyFor(sheetRowIdx, c)];
                            final cPx = cSt?.fontSize != null
                                ? (cSt!.fontSize! * 1.15).clamp(9.0, 60.0)
                                : dataFontPx;
                            if (cPx > rowMaxPx) rowMaxPx = cPx;
                            final val = c < filtered.rows[r].length
                                ? filtered.rows[r][c]
                                : '';
                            final charW = math.max(5.5, cPx * 0.62);
                            final charsPerLine =
                                math.max(5, ((colWidths[c] - 20) / charW).floor());
                            final est =
                                (val.trim().length / charsPerLine).ceil();
                            if (est > maxLines) maxLines = est;
                          }
                          return (22.0 +
                                  maxLines.clamp(1, 3) * (rowMaxPx * 1.45))
                              .clamp(46.0, 190.0);
                        },
                      );

                      final showAllWalls =
                          fmt.borderMode == ExcelBorderMode.allBorders ||
                              fmt.borderMode == ExcelBorderMode.thickAllBorders;
                      final showOuterBox =
                          fmt.borderMode == ExcelBorderMode.outerAndHeader;
                      final showHeaderBottom =
                          fmt.borderMode != ExcelBorderMode.none;
                      final borderStroke =
                          fmt.borderMode == ExcelBorderMode.thickAllBorders
                              ? 1.5
                              : 0.9;
                      final gridBorder = showAllWalls || showOuterBox || showHeaderBottom
                          ? BorderSide(
                              color: customBorderColor,
                              width: borderStroke,
                            )
                          : BorderSide.none;
                      final innerBorder =
                          showAllWalls ? gridBorder : BorderSide.none;
                      final headerBottomSide = showHeaderBottom
                          ? BorderSide(
                              color: customBorderColor,
                              width: fmt.borderMode ==
                                          ExcelBorderMode.thickAllBorders ||
                                      showOuterBox
                                  ? 1.6
                                  : 1.1,
                            )
                          : BorderSide.none;

                      if (activeMatchCell != null) {
                        _scheduleScrollToCell(
                          activeMatchCell.r,
                          activeMatchCell.c,
                          rowHeights,
                          colWidths,
                          '${searchQ}_${activeMatchIdx}_${filtered.rows.length}',
                        );
                      }

                      return Column(
                        children: [
                          // Sticky Header Row
                          Container(
                            height: headerHeight,
                            decoration: BoxDecoration(
                              color: fmt.plainWhite
                                  ? scheme.surface
                                  : headerBgColor.withValues(alpha: 0.94),
                              border: Border(
                                top: showOuterBox || showAllWalls
                                    ? gridBorder
                                    : BorderSide.none,
                                bottom: headerBottomSide,
                              ),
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
                                    fontFamilyOverride: fmt.fontFamily,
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
                                                : _selectionMode &&
                                                        filtered.rows.isNotEmpty
                                                    ? () {
                                                        HapticFeedback
                                                            .selectionClick();
                                                        setState(() {
                                                          if (_selStart != null &&
                                                              _selStart!.row ==
                                                                  0 &&
                                                              _selEnd?.row ==
                                                                  filtered.rows
                                                                          .length -
                                                                      1) {
                                                            _selEnd = (
                                                              row: filtered.rows
                                                                      .length -
                                                                  1,
                                                              col: i,
                                                            );
                                                          } else {
                                                            _selStart = (
                                                              row: 0,
                                                              col: i,
                                                            );
                                                            _selEnd = (
                                                              row: filtered.rows
                                                                      .length -
                                                                  1,
                                                              col: i,
                                                            );
                                                          }
                                                        });
                                                      }
                                                    : () =>
                                                        _showColumnActionsSheet(
                                                          i,
                                                          visibleRowCount:
                                                              filtered
                                                                  .rows.length,
                                                        ),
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
                                                  right: (showAllWalls &&
                                                              i < colCount - 1) ||
                                                          (showOuterBox &&
                                                              i == colCount - 1)
                                                      ? gridBorder
                                                      : BorderSide.none,
                                                ),
                                              ),
                                              child: () {
                                                final hStyle = _preview
                                                    .cellStyles[ExcelCellStyleInfo
                                                        .keyFor(
                                                            _preview
                                                                .headerRowIndex,
                                                            i)];
                                                final hColor = hStyle?.fontColorHex !=
                                                        null
                                                    ? parseExcelHexColor(
                                                        hStyle!.fontColorHex!,
                                                        headerFgColor,
                                                      )
                                                    : headerFgColor;
                                                final hFontPx = hStyle?.fontSize !=
                                                        null
                                                    ? (hStyle!.fontSize! * 1.15)
                                                        .clamp(9.0, 60.0)
                                                    : headerFontPx;
                                                return _ExcelCellBox(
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
                                                  headerColorOverride: hColor,
                                                  fontFamilyOverride:
                                                      hStyle?.fontFamily ??
                                                          fmt.fontFamily,
                                                  fontSizeOverride: hFontPx,
                                                  italic:
                                                      hStyle?.italic ?? false,
                                                  underline:
                                                      hStyle?.underline ??
                                                          false,
                                                );
                                              }(),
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
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            _searchCtrl.text.isNotEmpty
                                                ? Icons.search_off_rounded
                                                : Icons.table_rows_outlined,
                                            size: 36,
                                            color: scheme.primary.withValues(alpha: 0.65),
                                          ),
                                          const SizedBox(height: 10),
                                          Text(
                                            _searchCtrl.text.isNotEmpty
                                                ? 'No matching rows found.'
                                                : 'No rows yet in this tab.',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleSmall,
                                          ),
                                          const SizedBox(height: 10),
                                          if (_searchCtrl.text.isNotEmpty)
                                            OutlinedButton.icon(
                                              onPressed: () {
                                                _searchCtrl.clear();
                                                setState(() {});
                                              },
                                              icon: const Icon(Icons.clear_rounded, size: 17),
                                              label: const Text('Clear Search'),
                                            )
                                          else if (canEditSheet)
                                            FilledButton.tonalIcon(
                                              onPressed: _isBusy ? null : _addRowDialog,
                                              icon: const Icon(Icons.add_rounded, size: 18),
                                              label: const Text('Add First Row'),
                                            )
                                          else
                                            OutlinedButton.icon(
                                              onPressed: _isBusy
                                                  ? null
                                                  : _enableEditAccessQuick,
                                              icon: const Icon(
                                                Icons.lock_open_rounded,
                                                size: 18,
                                              ),
                                              label: Text(
                                                canManagePolicy
                                                    ? 'Enable Edit Access'
                                                    : 'View Only',
                                              ),
                                            ),
                                        ],
                                      ),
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
                                                        : _selectionMode
                                                            ? () {
                                                                HapticFeedback
                                                                    .selectionClick();
                                                                setState(() {
                                                                  if (_selStart !=
                                                                          null &&
                                                                      _selStart!
                                                                              .col ==
                                                                          0 &&
                                                                      _selEnd?.col ==
                                                                          colCount -
                                                                              1) {
                                                                    _selEnd = (
                                                                      row: r,
                                                                      col: colCount -
                                                                          1,
                                                                    );
                                                                  } else {
                                                                    _selStart = (
                                                                      row: r,
                                                                      col: 0,
                                                                    );
                                                                    _selEnd = (
                                                                      row: r,
                                                                      col: colCount -
                                                                          1,
                                                                    );
                                                                  }
                                                                });
                                                              }
                                                            : () =>
                                                                _showRowActionsSheet(
                                                                  displayRowNumber:
                                                                      r + 1,
                                                                  displayRowIdx:
                                                                      r,
                                                                  sheetRowIndex:
                                                                      filtered
                                                                              .sheetRowIndices[
                                                                          r],
                                                                  colCount:
                                                                      colCount,
                                                                ),
                                                    child: Container(
                                                      width: rowNumWidth,
                                                      height: rowHeights[r],
                                                      alignment:
                                                          Alignment.center,
                                                      decoration: BoxDecoration(
                                                        color: (selBounds !=
                                                                    null &&
                                                                r >=
                                                                    selBounds
                                                                        .minR &&
                                                                r <=
                                                                    selBounds
                                                                        .maxR)
                                                            ? scheme.primary
                                                                .withValues(
                                                                    alpha: 0.16)
                                                            : (r.isOdd
                                                                ? scheme
                                                                    .surfaceContainerHighest
                                                                    .withValues(
                                                                        alpha:
                                                                            0.35)
                                                                : scheme
                                                                    .surface),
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
                                                              ? customStripeColor
                                                              : scheme.surface,
                                                          border: Border(
                                                            bottom: (showAllWalls ||
                                                                    (showOuterBox &&
                                                                        r ==
                                                                            filtered.rows.length -
                                                                                1))
                                                                ? gridBorder
                                                                : BorderSide.none,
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
                                                                final isSearchHit = searchQ
                                                                        .isNotEmpty &&
                                                                    displayVal
                                                                        .toLowerCase()
                                                                        .contains(
                                                                            searchQ);
                                                                final isActiveMatch =
                                                                    activeMatchCell !=
                                                                            null &&
                                                                        activeMatchCell
                                                                                .r ==
                                                                            r &&
                                                                        activeMatchCell
                                                                                .c ==
                                                                            c;
                                                                final isCellSelected =
                                                                    selBounds !=
                                                                            null &&
                                                                        r >=
                                                                            selBounds
                                                                                .minR &&
                                                                        r <=
                                                                            selBounds
                                                                                .maxR &&
                                                                        c >=
                                                                            selBounds
                                                                                .minC &&
                                                                        c <=
                                                                            selBounds
                                                                                .maxC;
                                                                final baseTint =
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
                                                                final isEditingCell =
                                                                    _editingCell?.sheetRow ==
                                                                            sheetRowIdx &&
                                                                        _editingCell?.col ==
                                                                            c;
                                                                final tintColor = isActiveMatch
                                                                    ? Colors
                                                                        .amber
                                                                        .withValues(
                                                                            alpha:
                                                                                0.42)
                                                                    : isSearchHit
                                                                        ? Colors
                                                                            .amber
                                                                            .withValues(
                                                                                alpha: 0.22)
                                                                        : isEditingCell
                                                                            ? scheme.primary.withValues(
                                                                                alpha: 0.14)
                                                                            : isCellSelected
                                                                                ? scheme.primary.withValues(
                                                                                    alpha: 0.16)
                                                                                : baseTint;
                                                                return InkWell(
                                                                  onLongPress:
                                                                      _isBusy
                                                                          ? null
                                                                          : () {
                                                                              HapticFeedback.mediumImpact();
                                                                              setState(() {
                                                                                _selectionMode = true;
                                                                                _showSearchAndStats = false;
                                                                                _selStart = (
                                                                                  row: r,
                                                                                  col: c,
                                                                                );
                                                                                _selEnd = (
                                                                                  row: r,
                                                                                  col: c,
                                                                                );
                                                                              });
                                                                            },
                                                                  onTap: _isBusy
                                                                      ? null
                                                                      : () {
                                                                          if (_pendingFormulaToPlace !=
                                                                              null) {
                                                                            _writeFormulaToCell(
                                                                              sheetRowIndex:
                                                                                  sheetRowIdx,
                                                                              colIndex:
                                                                                  c,
                                                                              formula:
                                                                                  _pendingFormulaToPlace!,
                                                                            );
                                                                            return;
                                                                          }
                                                                          if (_selectionMode) {
                                                                            HapticFeedback
                                                                                .selectionClick();
                                                                            setState(() {
                                                                              if (_selStart == null ||
                                                                                  (_selStart != _selEnd)) {
                                                                                _selStart = (
                                                                                  row: r,
                                                                                  col: c,
                                                                                );
                                                                                _selEnd = (
                                                                                  row: r,
                                                                                  col: c,
                                                                                );
                                                                              } else {
                                                                                _selEnd = (
                                                                                  row: r,
                                                                                  col: c,
                                                                                );
                                                                              }
                                                                            });
                                                                            return;
                                                                          }
                                                                          if (_editingCell != null &&
                                                                              _formulaBarCtrl.text.trim().startsWith('=') &&
                                                                              !(_editingCell!.sheetRow == sheetRowIdx &&
                                                                                  _editingCell!.col == c)) {
                                                                            final refToken =
                                                                                '${ExcelService.indexToColumnLetter(c)}${sheetRowIdx + 1}';
                                                                            _insertIntoFormulaBar(refToken);
                                                                            HapticFeedback.selectionClick();
                                                                            return;
                                                                          }
                                                                          if (_editingCell != null &&
                                                                              _editingCell!.sheetRow == sheetRowIdx &&
                                                                              _editingCell!.col == c) {
                                                                            _formulaBarFocus.requestFocus();
                                                                            return;
                                                                          }
                                                                          if (_editingCell == null) {
                                                                            _activateInlineCell(
                                                                              sheetRowIndex: sheetRowIdx,
                                                                              colIndex: c,
                                                                              displayRow: r,
                                                                              rawVal: rawEditableVal,
                                                                            );
                                                                            return;
                                                                          }
                                                                          Future<void>(() async {
                                                                            await _commitInlineEdit(
                                                                              filteredRows: filtered.rows,
                                                                              filteredSheetRowIndices: filtered.sheetRowIndices,
                                                                              colCount: colCount,
                                                                            );
                                                                            if (!mounted) return;
                                                                            _activateInlineCell(
                                                                              sheetRowIndex: sheetRowIdx,
                                                                              colIndex: c,
                                                                              displayRow: r,
                                                                              rawVal: rawEditableVal,
                                                                            );
                                                                          });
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
                                                                      border: isActiveMatch
                                                                          ? Border.all(
                                                                              color: Colors.amber.shade800,
                                                                              width: 2.2,
                                                                            )
                                                                          : isEditingCell
                                                                              ? Border.all(
                                                                                  color: scheme.primary,
                                                                                  width: 2.2,
                                                                                )
                                                                              : isCellSelected
                                                                                  ? Border.all(
                                                                                      color: scheme.primary,
                                                                                      width: 1.5,
                                                                                    )
                                                                                  : Border(
                                                                                      right: (showAllWalls && c < colCount - 1) || (showOuterBox && c == colCount - 1)
                                                                                          ? (innerBorder != BorderSide.none ? innerBorder : gridBorder)
                                                                                          : BorderSide.none,
                                                                                    ),
                                                                    ),
                                                                    child: () {
                                                                      final cellStyle = _preview.cellStyles[
                                                                          ExcelCellStyleInfo.keyFor(
                                                                              sheetRowIdx,
                                                                              c)];
                                                                      final cellFontPx = cellStyle?.fontSize != null
                                                                          ? (cellStyle!.fontSize! * 1.15).clamp(9.0, 60.0)
                                                                          : dataFontPx;
                                                                      final cellColor = cellStyle?.fontColorHex != null
                                                                          ? parseExcelHexColor(
                                                                              cellStyle!.fontColorHex!,
                                                                              scheme.onSurface,
                                                                            )
                                                                          : null;
                                                                      return _ExcelCellBox(
                                                                        text: isFormulaCell &&
                                                                                displayVal !=
                                                                                    rawEditableVal
                                                                            ? 'fx $displayVal'
                                                                            : displayVal,
                                                                        fontFamilyOverride:
                                                                            cellStyle?.fontFamily ??
                                                                                fmt.fontFamily,
                                                                        fontSizeOverride:
                                                                            cellFontPx,
                                                                        bold:
                                                                            cellStyle?.bold ??
                                                                                false,
                                                                        italic:
                                                                            cellStyle?.italic ??
                                                                                false,
                                                                        underline:
                                                                            cellStyle?.underline ??
                                                                                false,
                                                                        textColorOverride:
                                                                            cellColor,
                                                                      );
                                                                    }(),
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
          if (_pendingFormulaToPlace != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.s16,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: AppTheme.accent.withValues(alpha: 0.14),
                border: Border(
                  top: BorderSide(
                    color: AppTheme.accent.withValues(alpha: 0.45),
                  ),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.touch_app_rounded,
                    color: AppTheme.accent,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tap any cell to place $_pendingFormulaToPlace',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.accent,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () =>
                        setState(() => _pendingFormulaToPlace = null),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            )
          else if (_selectionMode || selBounds != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(
                AppTheme.s16,
                8,
                AppTheme.s16,
                8,
              ),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                border: Border(
                  top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.7),
                  ),
                ),
              ),
              child: selBounds == null
                  ? Row(
                      children: [
                        Icon(
                          Icons.highlight_alt_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Select Mode: tap start cell & end cell (or tap # row / header) for SUM & formulas',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => setState(() {
                            _selectionMode = false;
                            _clearSelection();
                          }),
                          child: const Text('Exit'),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '$selRangeLabel • $selectedTotalCells cells',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                selectedNumbers.isNotEmpty
                                    ? 'SUM: ${ExcelAutomationService.formatCompactNumber(selSum)} • Avg: ${ExcelAutomationService.formatCompactNumber(selAvg)} • Count: ${selectedNumbers.length}'
                                    : '$selectedNonEmpty non-empty',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 30,
                              ),
                              tooltip: 'Copy summary',
                              onPressed: () async {
                                final text = selectedNumbers.isNotEmpty
                                    ? ExcelAutomationService
                                        .formatCompactNumber(selSum)
                                    : '$selectedTotalCells cells ($selRangeLabel)';
                                await Clipboard.setData(
                                  ClipboardData(text: text),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Copied $text')),
                                  );
                                }
                              },
                              icon: const Icon(Icons.copy_rounded, size: 16),
                            ),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 30,
                              ),
                              tooltip: 'Clear selection',
                              onPressed: () => setState(() {
                                _clearSelection();
                                _selectionMode = false;
                              }),
                              icon: const Icon(Icons.close_rounded, size: 17),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 32,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              if (canEditSheet) ...[
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(
                                    Icons.format_size_rounded,
                                    size: 14,
                                  ),
                                  label: Text(
                                    selectedTotalCells == 1
                                        ? 'Text, Font & Size'
                                        : 'Size & Font ($selectedTotalCells)',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  onPressed: () =>
                                      _showSelectedCellsStyleSheet(
                                    bounds: selBounds,
                                    filteredSheetRowIndices:
                                        filtered.sheetRowIndices,
                                    filteredRows: filtered.rows,
                                    rangeLabel: selRangeLabel,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              for (final fn in const [
                                'SUM',
                                'AVERAGE',
                                'COUNT',
                                'MIN',
                                'MAX',
                              ]) ...[
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(
                                    Icons.functions_rounded,
                                    size: 14,
                                  ),
                                  label: Text(
                                    '=$fn',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  onPressed: () =>
                                      _showPlaceFormulaActionSheet(
                                    fnName: fn,
                                    rangeA1: selRangeLabel,
                                    bounds: selBounds,
                                    filteredSheetRowIndices:
                                        filtered.sheetRowIndices,
                                    colCount: colCount,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              if (selectedTotalCells == 1)
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: Icon(
                                    canEditSheet
                                        ? Icons.edit_outlined
                                        : Icons.visibility_outlined,
                                    size: 14,
                                  ),
                                  label: Text(
                                    canEditSheet ? 'Edit Cell' : 'Inspect Cell',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  onPressed: () {
                                    final r = selBounds.minR;
                                    final c = selBounds.minC;
                                    final sheetRowIdx =
                                        filtered.sheetRowIndices[r];
                                    final origIdx = _preview
                                        .sampleRowSheetIndices
                                        .indexOf(sheetRowIdx);
                                    final rawVal = (origIdx >= 0 &&
                                            origIdx <
                                                _preview.sampleRows.length &&
                                            c <
                                                _preview
                                                    .sampleRows[origIdx].length)
                                        ? _preview.sampleRows[origIdx][c]
                                        : (c < filtered.rows[r].length
                                            ? filtered.rows[r][c]
                                            : '');
                                    final colHeader = c <
                                                _preview.headers.length &&
                                            _preview.headers[c]
                                                .trim()
                                                .isNotEmpty
                                        ? _preview.headers[c].trim()
                                        : 'Col ${ExcelService.indexToColumnLetter(c)}';
                                    _editCellDialog(
                                      rowIndex: sheetRowIdx,
                                      colIndex: c,
                                      currentValue: rawVal,
                                      title: 'Edit $colHeader (Row ${r + 1})',
                                    );
                                  },
                                ),
                            ],
                          ),
                        ),
                      ],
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
            8,
            AppTheme.s16,
            MediaQuery.paddingOf(context).bottom + 10,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: canEditSheet
                        ? FilledButton.tonalIcon(
                            onPressed: _isBusy ? null : _addRowDialog,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Add Row', maxLines: 1),
                            ),
                          )
                        : OutlinedButton.icon(
                            onPressed:
                                _isBusy ? null : _enableEditAccessQuick,
                            icon: const Icon(
                              Icons.lock_open_rounded,
                              size: 18,
                              color: AppTheme.warning,
                            ),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                canManagePolicy ? 'Enable Edit' : 'View Only',
                                maxLines: 1,
                              ),
                            ),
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
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Tools & Style', maxLines: 1),
                      ),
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
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Google Sheet', maxLines: 1),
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
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Done', maxLines: 1),
                      ),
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
  final Color? textColorOverride;
  final String? fontFamilyOverride;
  final double? fontSizeOverride;
  final bool bold;
  final bool italic;
  final bool underline;

  const _ExcelCellBox({
    required this.text,
    this.isHeader = false,
    this.isRowNumber = false,
    this.alignCenter = false,
    this.headerColorOverride,
    this.textColorOverride,
    this.fontFamilyOverride,
    this.fontSizeOverride,
    this.bold = false,
    this.italic = false,
    this.underline = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resolvedColor = isHeader
        ? (headerColorOverride ?? scheme.primary)
        : (textColorOverride ??
            (isRowNumber
                ? scheme.onSurface.withValues(alpha: 0.5)
                : scheme.onSurface));
    final resolvedWeight = (isHeader || bold)
        ? FontWeight.w700
        : (isRowNumber ? FontWeight.w600 : FontWeight.w500);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Text(
        text.isEmpty ? ' ' : text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        textAlign: alignCenter ? TextAlign.center : TextAlign.start,
        style: AppTheme.excelTextStyleFor(
          fontFamilyOverride,
          fontSize: fontSizeOverride ?? (isHeader ? 12.5 : 13),
          fontWeight: resolvedWeight,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          underline: underline,
          color: resolvedColor,
        ),
      ),
    );
  }
}

class _CellEditStyleOutcome {
  final String text;
  final String fontFamily;
  final int fontSize;
  final bool bold;
  final bool italic;
  final bool underline;
  final String? fontColorHex;
  final bool clearFontColor;
  final bool applyToWholeColumn;

  const _CellEditStyleOutcome({
    required this.text,
    required this.fontFamily,
    required this.fontSize,
    required this.bold,
    required this.italic,
    required this.underline,
    this.fontColorHex,
    this.clearFontColor = false,
    this.applyToWholeColumn = false,
  });
}

class _CellRangeStyleOutcome {
  final String fontFamily;
  final int fontSize;
  final bool bold;
  final bool italic;
  final bool underline;
  final String? fontColorHex;
  final bool clearFontColor;
  final bool resetToDefault;
  final String findText;
  final String replaceText;

  const _CellRangeStyleOutcome({
    required this.fontFamily,
    required this.fontSize,
    required this.bold,
    required this.italic,
    required this.underline,
    this.fontColorHex,
    this.clearFontColor = false,
    this.resetToDefault = false,
    this.findText = '',
    this.replaceText = '',
  });
}

const List<({String label, String? hex})> _kCellTextColors = [
  (label: 'Default', hex: null),
  (label: 'Black', hex: '#0F172A'),
  (label: 'Blue', hex: '#1D4ED8'),
  (label: 'Green', hex: '#059669'),
  (label: 'Red', hex: '#DC2626'),
  (label: 'Purple', hex: '#7C3AED'),
  (label: 'Orange', hex: '#EA580C'),
  (label: 'Teal', hex: '#0F766E'),
];

class _EditCellSheet extends StatefulWidget {
  final String title;
  final String initialValue;
  final String? cellRef;
  final String? suggestedColRange;
  final String? suggestedRowRange;
  final String initialFontFamily;
  final int initialFontSize;
  final bool initialBold;
  final bool initialItalic;
  final bool initialUnderline;
  final String? initialFontColorHex;
  final bool initialFocusStyleSection;

  const _EditCellSheet({
    required this.title,
    required this.initialValue,
    this.cellRef,
    this.suggestedColRange,
    this.suggestedRowRange,
    this.initialFontFamily = 'Times New Roman',
    this.initialFontSize = 11,
    this.initialBold = false,
    this.initialItalic = false,
    this.initialUnderline = false,
    this.initialFontColorHex,
    this.initialFocusStyleSection = false,
  });

  @override
  State<_EditCellSheet> createState() => _EditCellSheetState();
}

class _EditCellSheetState extends State<_EditCellSheet> {
  late final TextEditingController _ctrl;
  late final TextEditingController _replaceSelCtrl;
  late final TextEditingController _customSizeCtrl;
  late String _fontFamily;
  late int _fontSize;
  late bool _bold;
  late bool _italic;
  late bool _underline;
  String? _fontColorHex;
  bool _clearFontColor = false;
  bool _applyToWholeColumn = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
    _replaceSelCtrl = TextEditingController();
    _fontFamily = widget.initialFontFamily;
    _fontSize = widget.initialFontSize.clamp(6, 72);
    _customSizeCtrl = TextEditingController(text: '$_fontSize');
    _bold = widget.initialBold;
    _italic = widget.initialItalic;
    _underline = widget.initialUnderline;
    _fontColorHex = widget.initialFontColorHex;
    _ctrl.addListener(_onTextOrSelectionChanged);
  }

  void _onTextOrSelectionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTextOrSelectionChanged);
    _ctrl.dispose();
    _replaceSelCtrl.dispose();
    _customSizeCtrl.dispose();
    super.dispose();
  }

  void _insertText(String snippet, {bool replaceAll = false}) {
    if (replaceAll || _ctrl.text.trim().isEmpty) {
      _ctrl.text = snippet;
      _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
      return;
    }
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start : _ctrl.text.length;
    final end = sel.isValid ? sel.end : _ctrl.text.length;
    final next = _ctrl.text.replaceRange(start, end, snippet);
    _ctrl.text = next;
    _ctrl.selection = TextSelection.collapsed(offset: start + snippet.length);
  }

  String get _selectedSubstring {
    final sel = _ctrl.selection;
    if (!sel.isValid || sel.isCollapsed) return '';
    final start = sel.start.clamp(0, _ctrl.text.length);
    final end = sel.end.clamp(start, _ctrl.text.length);
    return start < end ? _ctrl.text.substring(start, end) : '';
  }

  void _replaceSelectedSubstring(String replacement) {
    final sel = _ctrl.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final start = sel.start.clamp(0, _ctrl.text.length);
    final end = sel.end.clamp(start, _ctrl.text.length);
    if (start >= end) return;
    final next = _ctrl.text.replaceRange(start, end, replacement);
    _ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: start,
        extentOffset: start + replacement.length,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selText = _selectedSubstring;
    final previewColor = _fontColorHex != null
        ? parseExcelHexColor(_fontColorHex!, scheme.onSurface)
        : scheme.onSurface;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: SingleChildScrollView(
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
                if (widget.cellRef != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      widget.cellRef!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Live preview so user can check text, size, font & style before saving
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Preview • $_fontFamily • ${_fontSize}pt',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _ctrl.text.isEmpty ? '(Empty cell)' : _ctrl.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.excelTextStyleFor(
                      _fontFamily,
                      fontSize: (_fontSize * 1.15).clamp(9.0, 56.0),
                      fontWeight: _bold ? FontWeight.w700 : FontWeight.w500,
                      fontStyle:
                          _italic ? FontStyle.italic : FontStyle.normal,
                      underline: _underline,
                      color: _ctrl.text.isEmpty
                          ? scheme.onSurfaceVariant
                          : previewColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 32,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  if (widget.suggestedColRange != null) ...[
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('=SUM(${widget.suggestedColRange})'),
                      onPressed: () => _insertText(
                        '=SUM(${widget.suggestedColRange})',
                        replaceAll: true,
                      ),
                    ),
                    const SizedBox(width: 6),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('=AVERAGE(${widget.suggestedColRange})'),
                      onPressed: () => _insertText(
                        '=AVERAGE(${widget.suggestedColRange})',
                        replaceAll: true,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (widget.suggestedRowRange != null) ...[
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('=SUM(${widget.suggestedRowRange})'),
                      onPressed: () => _insertText(
                        '=SUM(${widget.suggestedRowRange})',
                        replaceAll: true,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  for (final fn in const [
                    '=SUM(',
                    '=AVERAGE(',
                    '=COUNT(',
                    '=MIN(',
                    '=MAX(',
                    '+',
                    '-',
                    '*',
                    '/',
                    '(',
                    ')',
                    '%',
                  ]) ...[
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(fn),
                      onPressed: () => _insertText(
                        fn,
                        replaceAll: fn.startsWith('=') &&
                            !_ctrl.text.trim().startsWith('='),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _ctrl,
              autofocus: !widget.initialFocusStyleSection,
              maxLines: 4,
              minLines: 1,
              decoration: InputDecoration(
                labelText: 'Cell Text or =Formula',
                hintText: 'Type or select words inside to change text',
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_ctrl.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Select All Text',
                        onPressed: () {
                          _ctrl.selection = TextSelection(
                            baseOffset: 0,
                            extentOffset: _ctrl.text.length,
                          );
                        },
                        icon: const Icon(Icons.select_all_rounded, size: 18),
                      ),
                    if (_ctrl.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear',
                        onPressed: () => _ctrl.clear(),
                        icon: const Icon(Icons.clear_rounded, size: 18),
                      ),
                  ],
                ),
              ),
            ),
            if (selText.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Selected text: "$selText"',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _replaceSelCtrl,
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: 'Replace selected text...',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton.tonal(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                          onPressed: () {
                            _replaceSelectedSubstring(_replaceSelCtrl.text);
                            _replaceSelCtrl.clear();
                          },
                          child: const Text('Change'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('ABC'),
                          onPressed: () =>
                              _replaceSelectedSubstring(selText.toUpperCase()),
                        ),
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('abc'),
                          onPressed: () =>
                              _replaceSelectedSubstring(selText.toLowerCase()),
                        ),
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('Abc'),
                          onPressed: () {
                            final titled = selText.split(' ').map((w) {
                              if (w.isEmpty) return w;
                              return w[0].toUpperCase() +
                                  w.substring(1).toLowerCase();
                            }).join(' ');
                            _replaceSelectedSubstring(titled);
                          },
                        ),
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('Copy'),
                          onPressed: () =>
                              Clipboard.setData(ClipboardData(text: selText)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            // Text Size control
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Text Size ($_fontSize pt)',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton.outlined(
                  visualDensity: VisualDensity.compact,
                  onPressed: _fontSize <= 6
                      ? null
                      : () => setState(() {
                            _fontSize--;
                            _customSizeCtrl.text = '$_fontSize';
                          }),
                  icon: const Icon(Icons.remove_rounded, size: 17),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 52,
                  child: TextField(
                    controller: _customSizeCtrl,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 6,
                      ),
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v.trim());
                      if (n != null && n >= 6 && n <= 72) {
                        setState(() => _fontSize = n);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 4),
                IconButton.outlined(
                  visualDensity: VisualDensity.compact,
                  onPressed: _fontSize >= 72
                      ? null
                      : () => setState(() {
                            _fontSize++;
                            _customSizeCtrl.text = '$_fontSize';
                          }),
                  icon: const Icon(Icons.add_rounded, size: 17),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final sz in ExcelFormattingOptions.fontSizePresets) ...[
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('$sz'),
                      selected: _fontSize == sz,
                      onSelected: (_) => setState(() {
                        _fontSize = sz;
                        _customSizeCtrl.text = '$sz';
                      }),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Font (${ExcelFormattingOptions.fontPresets.length} Fonts)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final f in ExcelFormattingOptions.fontPresets) ...[
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        f,
                        style: AppTheme.excelTextStyleFor(f, fontSize: 12.5),
                      ),
                      selected: _fontFamily == f,
                      onSelected: (_) => setState(() => _fontFamily = f),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text(
                    'B',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  selected: _bold,
                  onSelected: (v) => setState(() => _bold = v),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text(
                    'I',
                    style: TextStyle(fontStyle: FontStyle.italic),
                  ),
                  selected: _italic,
                  onSelected: (v) => setState(() => _italic = v),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text(
                    'U',
                    style: TextStyle(decoration: TextDecoration.underline),
                  ),
                  selected: _underline,
                  onSelected: (v) => setState(() => _underline = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final c in _kCellTextColors) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() {
                              _fontColorHex = c.hex;
                              _clearFontColor = c.hex == null;
                            }),
                            child: Container(
                              width: 28,
                              height: 28,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: c.hex == null
                                    ? scheme.surfaceContainerHighest
                                    : parseExcelHexColor(
                                        c.hex!,
                                        scheme.onSurface,
                                      ),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _fontColorHex == c.hex
                                      ? scheme.primary
                                      : scheme.outlineVariant,
                                  width: _fontColorHex == c.hex ? 2.4 : 1.0,
                                ),
                              ),
                              child: c.hex == null
                                  ? Icon(
                                      Icons.format_color_reset_rounded,
                                      size: 14,
                                      color: scheme.onSurfaceVariant,
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Apply this Font & Size to entire column'),
              value: _applyToWholeColumn,
              onChanged: (v) => setState(() => _applyToWholeColumn = v ?? false),
            ),
            const SizedBox(height: 10),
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
                    onPressed: () => Navigator.pop(
                      context,
                      _CellEditStyleOutcome(
                        text: _ctrl.text,
                        fontFamily: _fontFamily,
                        fontSize: _fontSize,
                        bold: _bold,
                        italic: _italic,
                        underline: _underline,
                        fontColorHex: _fontColorHex,
                        clearFontColor: _clearFontColor,
                        applyToWholeColumn: _applyToWholeColumn,
                      ),
                    ),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Save Cell'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CellRangeStyleSheet extends StatefulWidget {
  final String rangeLabel;
  final int cellCount;
  final String samplePreviewText;
  final String initialFontFamily;
  final int initialFontSize;
  final bool initialBold;
  final bool initialItalic;
  final bool initialUnderline;
  final String? initialFontColorHex;

  const _CellRangeStyleSheet({
    required this.rangeLabel,
    required this.cellCount,
    required this.samplePreviewText,
    required this.initialFontFamily,
    required this.initialFontSize,
    required this.initialBold,
    required this.initialItalic,
    required this.initialUnderline,
    this.initialFontColorHex,
  });

  @override
  State<_CellRangeStyleSheet> createState() => _CellRangeStyleSheetState();
}

class _CellRangeStyleSheetState extends State<_CellRangeStyleSheet> {
  late final TextEditingController _findCtrl;
  late final TextEditingController _replaceCtrl;
  late final TextEditingController _customSizeCtrl;
  late String _fontFamily;
  late int _fontSize;
  late bool _bold;
  late bool _italic;
  late bool _underline;
  String? _fontColorHex;
  bool _clearFontColor = false;

  @override
  void initState() {
    super.initState();
    _findCtrl = TextEditingController();
    _replaceCtrl = TextEditingController();
    _fontFamily = widget.initialFontFamily;
    _fontSize = widget.initialFontSize.clamp(6, 72);
    _customSizeCtrl = TextEditingController(text: '$_fontSize');
    _bold = widget.initialBold;
    _italic = widget.initialItalic;
    _underline = widget.initialUnderline;
    _fontColorHex = widget.initialFontColorHex;
  }

  @override
  void dispose() {
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _customSizeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final previewColor = _fontColorHex != null
        ? parseExcelHexColor(_fontColorHex!, scheme.onSurface)
        : scheme.onSurface;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: SingleChildScrollView(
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
                const Icon(Icons.format_size_rounded, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Selected ${widget.rangeLabel} (${widget.cellCount} cells)',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Preview • $_fontFamily • ${_fontSize}pt',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.samplePreviewText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.excelTextStyleFor(
                      _fontFamily,
                      fontSize: (_fontSize * 1.15).clamp(9.0, 56.0),
                      fontWeight: _bold ? FontWeight.w700 : FontWeight.w500,
                      fontStyle: _italic ? FontStyle.italic : FontStyle.normal,
                      underline: _underline,
                      color: previewColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Text Size ($_fontSize pt)',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton.outlined(
                  visualDensity: VisualDensity.compact,
                  onPressed: _fontSize <= 6
                      ? null
                      : () => setState(() {
                            _fontSize--;
                            _customSizeCtrl.text = '$_fontSize';
                          }),
                  icon: const Icon(Icons.remove_rounded, size: 17),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 52,
                  child: TextField(
                    controller: _customSizeCtrl,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 6,
                      ),
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v.trim());
                      if (n != null && n >= 6 && n <= 72) {
                        setState(() => _fontSize = n);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 4),
                IconButton.outlined(
                  visualDensity: VisualDensity.compact,
                  onPressed: _fontSize >= 72
                      ? null
                      : () => setState(() {
                            _fontSize++;
                            _customSizeCtrl.text = '$_fontSize';
                          }),
                  icon: const Icon(Icons.add_rounded, size: 17),
                ),
              ],
            ),
            Slider(
              value: _fontSize.clamp(6, 48).toDouble(),
              min: 6,
              max: 48,
              divisions: 42,
              label: '$_fontSize pt',
              onChanged: (v) => setState(() {
                _fontSize = v.round();
                _customSizeCtrl.text = '$_fontSize';
              }),
            ),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final sz in ExcelFormattingOptions.fontSizePresets) ...[
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text('$sz'),
                      selected: _fontSize == sz,
                      onSelected: (_) => setState(() {
                        _fontSize = sz;
                        _customSizeCtrl.text = '$sz';
                      }),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'All Fonts (${ExcelFormattingOptions.fontPresets.length})',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final f in ExcelFormattingOptions.fontPresets)
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      f,
                      style: AppTheme.excelTextStyleFor(f, fontSize: 12.5),
                    ),
                    selected: _fontFamily == f,
                    onSelected: (_) => setState(() => _fontFamily = f),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text(
                    'B',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  selected: _bold,
                  onSelected: (v) => setState(() => _bold = v),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text(
                    'I',
                    style: TextStyle(fontStyle: FontStyle.italic),
                  ),
                  selected: _italic,
                  onSelected: (v) => setState(() => _italic = v),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text(
                    'U',
                    style: TextStyle(decoration: TextDecoration.underline),
                  ),
                  selected: _underline,
                  onSelected: (v) => setState(() => _underline = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final c in _kCellTextColors) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() {
                              _fontColorHex = c.hex;
                              _clearFontColor = c.hex == null;
                            }),
                            child: Container(
                              width: 28,
                              height: 28,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: c.hex == null
                                    ? scheme.surfaceContainerHighest
                                    : parseExcelHexColor(
                                        c.hex!,
                                        scheme.onSurface,
                                      ),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _fontColorHex == c.hex
                                      ? scheme.primary
                                      : scheme.outlineVariant,
                                  width: _fontColorHex == c.hex ? 2.4 : 1.0,
                                ),
                              ),
                              child: c.hex == null
                                  ? Icon(
                                      Icons.format_color_reset_rounded,
                                      size: 14,
                                      color: scheme.onSurfaceVariant,
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Change Text Inside Selected Cells (Optional)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _findCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Find text',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _replaceCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Replace with',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(
                    context,
                    _CellRangeStyleOutcome(
                      fontFamily: _fontFamily,
                      fontSize: _fontSize,
                      bold: false,
                      italic: false,
                      underline: false,
                      clearFontColor: true,
                      resetToDefault: true,
                    ),
                  ),
                  child: const Text('Reset'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(
                      context,
                      _CellRangeStyleOutcome(
                        fontFamily: _fontFamily,
                        fontSize: _fontSize,
                        bold: _bold,
                        italic: _italic,
                        underline: _underline,
                        fontColorHex: _fontColorHex,
                        clearFontColor: _clearFontColor,
                        findText: _findCtrl.text,
                        replaceText: _replaceCtrl.text,
                      ),
                    ),
                    icon: const Icon(Icons.check_rounded),
                    label: Text('Apply to ${widget.cellCount} Cells'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
