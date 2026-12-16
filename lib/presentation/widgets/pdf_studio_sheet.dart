import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/document_import_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/pdf_report_service.dart';
import '../../domain/entities/scanning.dart';
import '../providers/app_providers.dart';
import 'excel_preview_sheet.dart';
import 'scan_to_sheet_popup.dart';

/// Opens the interactive PDF Viewer & two-way Excel ↔ PDF Converter.
/// - Tab 0 (`Excel -> PDF`): Live multi-page PDF viewer with Auto/Portrait/Landscape,
///   All-Tabs toggle, Totals Row, Gridlines, Save, Print, and Share actions.
/// - Tab 1 (`PDF -> Excel`): Pick any PDF, inspect pages visually with pinch-zoom,
///   and convert structured tables or scanned pages straight into `.xlsx`.
Future<void> showPdfConverterStudio(
  BuildContext context,
  WidgetRef ref, {
  ExcelWorkbookPreview? initialPreview,
  int initialTab = 0,
  Uint8List? initialPdfBytes,
  String? initialPdfName,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => PdfConverterStudioScreen(
        initialPreview: initialPreview,
        initialTab: initialTab,
        initialPdfBytes: initialPdfBytes,
        initialPdfName: initialPdfName,
      ),
    ),
  );
}

class PdfConverterStudioScreen extends ConsumerStatefulWidget {
  final ExcelWorkbookPreview? initialPreview;
  final int initialTab;
  final Uint8List? initialPdfBytes;
  final String? initialPdfName;

  const PdfConverterStudioScreen({
    super.key,
    this.initialPreview,
    this.initialTab = 0,
    this.initialPdfBytes,
    this.initialPdfName,
  });

  @override
  ConsumerState<PdfConverterStudioScreen> createState() =>
      _PdfConverterStudioScreenState();
}

enum _PdfOrientationMode { auto, portrait, landscape }

class _PdfConverterStudioScreenState
    extends ConsumerState<PdfConverterStudioScreen> {
  late int _tab;
  ExcelWorkbookPreview? _preview;
  _PdfOrientationMode _orientation = _PdfOrientationMode.auto;
  bool _includeAllTabs = false;
  bool _includeTotalsRow = false;
  bool _showGridLines = true;
  bool _isBuildingPdf = false;
  Uint8List? _generatedPdfBytes;
  String? _pdfError;

  // PDF -> Excel state
  Uint8List? _importedPdfBytes;
  String? _importedPdfName;
  final List<Uint8List> _renderedPdfPages = [];
  bool _isRenderingPdfPages = false;
  bool _isExtractingPdf = false;
  int _activePdfPage = 0;
  List<String> _extractedPdfTextLines = const [];

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 1);
    _preview = widget.initialPreview;
    _importedPdfBytes = widget.initialPdfBytes;
    _importedPdfName = widget.initialPdfName;
    if (_preview != null) {
      _rebuildExcelPdf();
    }
    if (_importedPdfBytes != null) {
      _loadPdfPreviewPages(_importedPdfBytes!);
    }
  }

  Future<void> _rebuildExcelPdf() async {
    final active = _preview ?? ref.read(workspaceProvider).excelPreview;
    if (active == null) return;
    setState(() {
      _preview = active;
      _isBuildingPdf = true;
      _pdfError = null;
    });
    try {
      final excelSvc = ref.read(excelServiceProvider);
      final pdfSvc = ref.read(pdfReportServiceProvider);
      final brand = ref.read(brandReportConfigProvider);
      final email = ref.read(workspaceProvider).googleAccount?.email;

      List<PdfSheetTabData>? extraTabs;
      if (_includeAllTabs && active.sheetNames.length > 1) {
        final extras = <PdfSheetTabData>[];
        for (final name in active.sheetNames) {
          if (name == active.activeSheet) continue;
          try {
            final tabPreview = await excelSvc.inspectWorkbook(
              active.filePath,
              preferredSheet: name,
            );
            extras.add(
              PdfSheetTabData(
                sheetName: tabPreview.activeSheet,
                headers: tabPreview.headers,
                rows: tabPreview.sampleRows,
              ),
            );
          } catch (_) {}
        }
        if (extras.isNotEmpty) extraTabs = extras;
      }

      final bool? landscapeFlag = switch (_orientation) {
        _PdfOrientationMode.auto => null,
        _PdfOrientationMode.portrait => false,
        _PdfOrientationMode.landscape => true,
      };

      final bytes = await pdfSvc.buildSheetPdf(
        title: active.fileName,
        sheetName: active.activeSheet,
        headers: active.headers,
        rows: active.sampleRows,
        accountEmail: email,
        brand: brand,
        landscape: landscapeFlag,
        showGridLines: _showGridLines,
        includeTotalsRow: _includeTotalsRow,
        extraTabs: extraTabs,
      );
      if (mounted) {
        setState(() {
          _generatedPdfBytes = bytes;
          _isBuildingPdf = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isBuildingPdf = false;
          _pdfError = '$e';
        });
      }
    }
  }

  Future<void> _pickExcelSessionForPdf() async {
    final ws = ref.read(workspaceProvider);
    if (ws.sessions.isEmpty) {
      final uploaded = await pickAndUploadExcelWorkbook(
        context,
        ref,
        activateOnCurrentSession: true,
        openEditorOnSuccess: false,
      );
      if (uploaded != null && mounted) {
        _preview = uploaded;
        await _rebuildExcelPdf();
      }
      return;
    }

    await showMobileBottomSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: SavedSheetsQuickPickerList(
          sessions: ws.sessions,
          activeSessionId: ws.activeSession?.id,
          onSelect: (session) async {
            Navigator.pop(ctx);
            await ref.read(workspaceProvider.notifier).selectSession(session);
            if (!mounted) return;
            _preview = ref.read(workspaceProvider).excelPreview;
            await _rebuildExcelPdf();
          },
        ),
      ),
    );
  }

  Future<void> _pickPdfFileToInspectAndConvert() async {
    try {
      final pickedList = await FilePicker.pickFiles(type: FileType.any);
      if (pickedList.isEmpty) return;
      final pf = pickedList.first;
      var bytes = await pf.readAsBytes().catchError((_) => Uint8List(0));
      if (bytes.isEmpty && pf.path != null && pf.path!.isNotEmpty) {
        bytes = await File(pf.path!).readAsBytes().catchError((_) => Uint8List(0));
      }
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Selected PDF file is empty.')),
          );
        }
        return;
      }
      final isPdfMagic = bytes.length >= 4 &&
          bytes[0] == 0x25 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x44 &&
          bytes[3] == 0x46;
      final isPdfExt = p.extension(pf.name).toLowerCase() == '.pdf';
      if (!isPdfExt && !isPdfMagic) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.warning,
              content: Text(
                '"${pf.name}" is not a PDF file. Please select a .pdf file.',
              ),
            ),
          );
        }
        return;
      }

      if (!mounted) return;
      setState(() {
        _importedPdfBytes = bytes;
        _importedPdfName = pf.name;
        _activePdfPage = 0;
        _renderedPdfPages.clear();
        _extractedPdfTextLines = DocumentImportService.extractTextLinesFromPdfBytes(
          bytes,
        );
      });
      await _loadPdfPreviewPages(bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.danger,
            content: Text('Could not open PDF: $e'),
          ),
        );
      }
    }
  }

  Future<void> _loadPdfPreviewPages(Uint8List pdfBytes) async {
    _extractedPdfTextLines =
        DocumentImportService.extractTextLinesFromPdfBytes(pdfBytes);
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      _isRenderingPdfPages = true;
      _renderedPdfPages.clear();
    });
    try {
      const maxPreviewPages = 15;
      await for (final page in Printing.raster(
        pdfBytes,
        pages: List<int>.generate(maxPreviewPages, (i) => i),
        dpi: 130,
      )) {
        final png = await page.toPng();
        if (!mounted) return;
        setState(() {
          _renderedPdfPages.add(png);
        });
      }
    } catch (_) {
      // Ignore EOF page termination or unavailable native rasterizer
    } finally {
      if (mounted) {
        setState(() => _isRenderingPdfPages = false);
      }
    }
  }

  Future<void> _convertPdfToExcel({bool quickSaveDirect = false}) async {
    final pdfBytes = _importedPdfBytes;
    final pdfName = _importedPdfName ?? 'Imported_Document.pdf';
    if (pdfBytes == null || pdfBytes.isEmpty) return;

    setState(() => _isExtractingPdf = true);
    try {
      final importer = ref.read(documentImportServiceProvider);
      final settings = ref.read(appSettingsProvider);
      final ws = ref.read(workspaceProvider);
      final numbersOnly =
          ws.activeSession?.valueType == ColumnValueType.number;

      final extraction = await importer.extractFromFile(
        bytes: pdfBytes,
        originalFileName: pdfName,
        ocrService: ref.read(ocrServiceProvider),
        tableDetector: ref.read(tableDetectorServiceProvider),
        aiVisionService: ref.read(aiVisionOcrServiceProvider),
        useAiVision: settings.useAiVisionOcr,
        numbersOnly: numbersOnly,
        hintContext: ws.excelPreview?.headers.join(', '),
      );

      if (!mounted) return;
      setState(() => _isExtractingPdf = false);

      if (quickSaveDirect &&
          extraction.tableGrid != null &&
          extraction.tableGrid!.cells.isNotEmpty) {
        final grid = extraction.tableGrid!;
        final headers = grid.detectedHeaders.isNotEmpty
            ? grid.detectedHeaders
            : List<String>.generate(
                grid.colCount,
                (c) => 'Column ${ExcelService.indexToColumnLetter(c)}',
              );
        final item = await ref
            .read(workspaceProvider.notifier)
            .importConvertedTableAsSession(
              title: extraction.suggestedSheetTitle,
              headers: headers,
              rows: grid.cells,
              activate: true,
              reloadAfter: true,
            );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.accent,
            content: Text(
              'Created "${item.session.title}" (${item.preview.totalDataRows} rows)!',
            ),
          ),
        );
        await showExcelWorkbookPreviewSheet(context, item.preview);
        return;
      }

      await showScanToSheetPopup(
        context,
        tableGrid: extraction.tableGrid,
        ocrResult: extraction.ocrResult,
        proofBytes: extraction.previewImageBytes ??
            (_renderedPdfPages.isNotEmpty ? _renderedPdfPages.first : null),
        sourceImageBytes: extraction.previewImageBytes ??
            (_renderedPdfPages.isNotEmpty ? _renderedPdfPages.first : null),
        initialNumbersOnly: numbersOnly,
        sourceFormatLabel: extraction.formatLabel,
        sourceFileName: extraction.sourceFileName,
        suggestedNewSheetTitle: extraction.suggestedSheetTitle,
        defaultCreateNewSheet: true,
        confirmOpensExcel: true,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isExtractingPdf = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.danger,
            content: Text('$e'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    _preview ??= ws.excelPreview;
    final preview = _preview;
    if (preview != null && _generatedPdfBytes == null && !_isBuildingPdf && _pdfError == null) {
      Future.microtask(_rebuildExcelPdf);
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: AppTheme.s8,
        title: const Text('PDF Viewer & Converter'),
        actions: [
          if (_tab == 0)
            IconButton(
              tooltip: 'Switch Excel Sheet',
              onPressed: _pickExcelSessionForPdf,
              icon: const Icon(Icons.swap_horiz_rounded),
            )
          else
            IconButton(
              tooltip: 'Pick PDF File',
              onPressed: _pickPdfFileToInspectAndConvert,
              icon: const Icon(Icons.folder_open_rounded),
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
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: 0,
                    icon: Icon(Icons.picture_as_pdf_outlined, size: 17),
                    label: Text('Excel → PDF'),
                  ),
                  ButtonSegment(
                    value: 1,
                    icon: Icon(Icons.table_view_outlined, size: 17),
                    label: Text('PDF → Excel'),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: (v) {
                  HapticFeedback.selectionClick();
                  setState(() => _tab = v.first);
                },
              ),
            ),
          ),
          Expanded(
            child: _tab == 0
                ? _buildExcelToPdfTab(context, preview)
                : _buildPdfToExcelTab(context),
          ),
        ],
      ),
    );
  }

  Widget _buildExcelToPdfTab(
    BuildContext context,
    ExcelWorkbookPreview? preview,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (preview == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.s24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.picture_as_pdf_outlined,
                size: 52,
                color: scheme.primary.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 12),
              Text(
                'No Active Excel Sheet',
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Upload an Excel file or switch to PDF → Excel to convert any PDF.',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _pickExcelSessionForPdf,
                icon: const Icon(Icons.upload_file_rounded),
                label: const Text('Select Excel Sheet'),
              ),
            ],
          ),
        ),
      );
    }

    final pdfBytes = _generatedPdfBytes;
    final cleanName = PdfReportService.buildCleanPdfFileName(preview.fileName);
    final isTestEnv = Platform.environment['FLUTTER_TEST'] == 'true';

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      PdfReportService.cleanPdfTitle(preview.fileName),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${preview.activeSheet} • ${preview.totalDataRows} rows × ${preview.headers.length} cols'
                      '${pdfBytes != null ? ' • ${(pdfBytes.length / 1024).toStringAsFixed(0)} KB' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _pickExcelSessionForPdf,
                child: const Text('Change'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: Text(
                  preview.headers.length >= 6
                      ? 'Auto (Landscape)'
                      : 'Auto (Portrait)',
                ),
                selected: _orientation == _PdfOrientationMode.auto,
                onSelected: (_) {
                  setState(() => _orientation = _PdfOrientationMode.auto);
                  _rebuildExcelPdf();
                },
              ),
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: const Text('Portrait'),
                selected: _orientation == _PdfOrientationMode.portrait,
                onSelected: (_) {
                  setState(() => _orientation = _PdfOrientationMode.portrait);
                  _rebuildExcelPdf();
                },
              ),
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: const Text('Landscape'),
                selected: _orientation == _PdfOrientationMode.landscape,
                onSelected: (_) {
                  setState(() => _orientation = _PdfOrientationMode.landscape);
                  _rebuildExcelPdf();
                },
              ),
              if (preview.sheetNames.length > 1)
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  label: Text('All Tabs (${preview.sheetNames.length})'),
                  selected: _includeAllTabs,
                  onSelected: (v) {
                    setState(() => _includeAllTabs = v);
                    _rebuildExcelPdf();
                  },
                ),
              FilterChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: const Text('Totals Row'),
                selected: _includeTotalsRow,
                onSelected: (v) {
                  setState(() => _includeTotalsRow = v);
                  _rebuildExcelPdf();
                },
              ),
              FilterChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: const Text('Gridlines'),
                selected: _showGridLines,
                onSelected: (v) {
                  setState(() => _showGridLines = v);
                  _rebuildExcelPdf();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: _isBuildingPdf
              ? const Center(child: CircularProgressIndicator())
              : _pdfError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Could not build PDF: $_pdfError',
                          style: TextStyle(color: AppTheme.danger),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : pdfBytes == null
                      ? const Center(child: CircularProgressIndicator())
                      : isTestEnv
                          ? _buildSimulatedA4PaperPreview(context, preview, pdfBytes)
                          : PdfPreview(
                              key: ValueKey(
                                '${preview.filePath}_${_orientation.name}_$_includeAllTabs'
                                '_$_includeTotalsRow$_showGridLines',
                              ),
                              build: (_) async => pdfBytes,
                              pdfFileName: cleanName,
                              useActions: false,
                              allowPrinting: false,
                              allowSharing: false,
                              canChangeOrientation: false,
                              canChangePageFormat: false,
                              canDebug: false,
                              maxPageWidth: 540,
                              scrollViewDecoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest
                                    .withValues(alpha: 0.45),
                              ),
                              onError: (_, err) => _buildSimulatedA4PaperPreview(
                                context,
                                preview,
                                pdfBytes,
                              ),
                            ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s8,
              AppTheme.s16,
              AppTheme.s12,
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: pdfBytes == null
                        ? null
                        : () async {
                            final path = await ref
                                .read(pdfReportServiceProvider)
                                .savePdfFile(
                                  bytes: pdfBytes,
                                  fileName: cleanName,
                                );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: AppTheme.accent,
                                  content: Text(
                                    'Saved PDF: ${p.basename(path)}',
                                  ),
                                ),
                              );
                            }
                          },
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Save', maxLines: 1),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: pdfBytes == null
                        ? null
                        : () => ref
                            .read(pdfReportServiceProvider)
                            .printOrSavePdfDialog(
                              bytes: pdfBytes,
                              fileName: cleanName,
                            ),
                    icon: const Icon(Icons.print_outlined, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Print', maxLines: 1),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: pdfBytes == null
                        ? null
                        : () => ref
                            .read(pdfReportServiceProvider)
                            .shareOrPrintPdf(
                              bytes: pdfBytes,
                              fileName: cleanName,
                            ),
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Share PDF', maxLines: 1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSimulatedA4PaperPreview(
    BuildContext context,
    ExcelWorkbookPreview preview,
    Uint8List pdfBytes,
  ) {
    final brand = ref.read(brandReportConfigProvider);
    final accent = Color(brand.accentArgb);
    final isLandscape = switch (_orientation) {
      _PdfOrientationMode.auto => preview.headers.length >= 6,
      _PdfOrientationMode.portrait => false,
      _PdfOrientationMode.landscape => true,
    };
    return Container(
      color: Theme.of(context)
          .colorScheme
          .surfaceContainerHighest
          .withValues(alpha: 0.45),
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Center(
        child: Card(
          elevation: 2,
          color: Colors.white,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        PdfReportService.cleanPdfTitle(preview.fileName),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        isLandscape ? 'A4 LANDSCAPE' : 'A4 PORTRAIT',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${preview.activeSheet} • ${preview.totalDataRows} rows • ${(pdfBytes.length / 1024).toStringAsFixed(1)} KB',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
                const Divider(height: 18),
                if (preview.headers.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Table(
                      defaultColumnWidth: const IntrinsicColumnWidth(),
                      border: _showGridLines
                          ? TableBorder.all(
                              color: const Color(0xFFCBD5E1),
                              width: 0.8,
                            )
                          : const TableBorder(
                              horizontalInside: BorderSide(
                                color: Color(0xFFE2E8F0),
                                width: 0.6,
                              ),
                            ),
                      children: [
                        TableRow(
                          decoration: BoxDecoration(color: accent),
                          children: [
                            for (final h in preview.headers)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                child: Text(
                                  h,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        for (var r = 0;
                            r <
                                (preview.sampleRows.length > 8
                                    ? 8
                                    : preview.sampleRows.length);
                            r++)
                          TableRow(
                            decoration: r.isOdd
                                ? const BoxDecoration(color: Color(0xFFF8FAFC))
                                : null,
                            children: [
                              for (var c = 0; c < preview.headers.length; c++)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  child: Text(
                                    c < preview.sampleRows[r].length
                                        ? preview.sampleRows[r][c]
                                        : '',
                                    style: const TextStyle(
                                      color: Colors.black87,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPdfToExcelTab(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pdfBytes = _importedPdfBytes;
    if (pdfBytes == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.s24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.picture_as_pdf_rounded,
                  size: 46,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Open & View Any PDF → Convert to Excel',
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Inspect PDF pages with pinch-zoom, then extract tables or scanned bills straight into an editable .xlsx file.',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _pickPdfFileToInspectAndConvert,
                icon: const Icon(Icons.upload_file_rounded),
                label: const Text('Pick PDF File to View & Convert'),
              ),
            ],
          ),
        ),
      );
    }

    final pageCount = _renderedPdfPages.length;
    final safePageIdx =
        pageCount == 0 ? 0 : _activePdfPage.clamp(0, pageCount - 1);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
          child: Row(
            children: [
              const Icon(Icons.picture_as_pdf_rounded, color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _importedPdfName ?? 'PDF Document',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${(pdfBytes.length / 1024).toStringAsFixed(0)} KB'
                      '${pageCount > 0 ? ' • Page ${safePageIdx + 1} of $pageCount' : _extractedPdfTextLines.isNotEmpty ? ' • ${_extractedPdfTextLines.length} lines ready' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _pickPdfFileToInspectAndConvert,
                child: const Text('Other PDF'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: _renderedPdfPages.isNotEmpty
              ? Column(
                  children: [
                    Expanded(
                      child: Container(
                        width: double.infinity,
                        color: scheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        child: InteractiveViewer(
                          minScale: 0.8,
                          maxScale: 4.0,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Image.memory(
                                _renderedPdfPages[safePageIdx],
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (pageCount > 1)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: safePageIdx > 0
                                  ? () => setState(
                                        () => _activePdfPage = safePageIdx - 1,
                                      )
                                  : null,
                              icon: const Icon(Icons.chevron_left_rounded),
                            ),
                            Text(
                              'Page ${safePageIdx + 1} / $pageCount',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            IconButton(
                              onPressed: safePageIdx < pageCount - 1
                                  ? () => setState(
                                        () => _activePdfPage = safePageIdx + 1,
                                      )
                                  : null,
                              icon: const Icon(Icons.chevron_right_rounded),
                            ),
                          ],
                        ),
                      ),
                  ],
                )
              : _isRenderingPdfPages
                  ? const Center(child: CircularProgressIndicator())
                  : _buildExtractedPdfLinesPreview(context),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s8,
              AppTheme.s16,
              AppTheme.s12,
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: _isExtractingPdf
                        ? null
                        : () => _convertPdfToExcel(quickSaveDirect: false),
                    icon: _isExtractingPdf
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.table_chart_rounded, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _isExtractingPdf
                            ? 'Converting...'
                            : 'Review & Convert to Excel',
                        maxLines: 1,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isExtractingPdf
                        ? null
                        : () => _convertPdfToExcel(quickSaveDirect: true),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Save .xlsx', maxLines: 1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExtractedPdfLinesPreview(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_extractedPdfTextLines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'Scanned or image-based PDF detected — tap "Review & Convert to Excel" to extract tables with OCR.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      );
    }
    return Container(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
      padding: const EdgeInsets.all(14),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: _extractedPdfTextLines.length > 60
              ? 60
              : _extractedPdfTextLines.length,
          separatorBuilder: (_, __) => const Divider(height: 10),
          itemBuilder: (_, i) {
            final line = _extractedPdfTextLines[i];
            final parts = line.split('\t');
            return Text(
              parts.join('  •  '),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w400,
                  ),
            );
          },
        ),
      ),
    );
  }
}
