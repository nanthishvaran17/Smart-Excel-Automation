import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/ai_vision_ocr_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/image_processing_service.dart';
import '../../data/services/ocr_service.dart';
import '../../data/services/permission_service.dart';
import '../../data/services/table_detector_service.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/excel_power_sheets.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/scan_to_sheet_popup.dart';
import 'setup_screen.dart';
import 'template_designer_screen.dart';

class _AutoBatchConfig {
  final List<String> headers;
  final Map<String, String> columnLettersByHeader;
  final String keyHeader;
  final bool matchByKey;
  final bool autoCameraOn;
  final int savedCount;
  final String? lastSavedSummary;
  final ScanResult? lastSavedResult;

  const _AutoBatchConfig({
    required this.headers,
    this.columnLettersByHeader = const {},
    this.keyHeader = '',
    this.matchByKey = true,
    this.autoCameraOn = true,
    this.savedCount = 0,
    this.lastSavedSummary,
    this.lastSavedResult,
  });

  String columnLetterFor(int index) {
    if (index >= 0 && index < headers.length) {
      final h = headers[index];
      final mapped = columnLettersByHeader[h];
      if (mapped != null && mapped.trim().isNotEmpty) {
        return mapped.trim().toUpperCase();
      }
    }
    return ExcelService.indexToColumnLetter(index);
  }

  String get keyColumnLetter {
    if (keyHeader.isNotEmpty) {
      final mapped = columnLettersByHeader[keyHeader];
      if (mapped != null && mapped.trim().isNotEmpty) {
        return mapped.trim().toUpperCase();
      }
    }
    return columnLetterFor(0);
  }

  _AutoBatchConfig copyWith({
    int? savedCount,
    String? lastSavedSummary,
    ScanResult? lastSavedResult,
    bool clearLastSaved = false,
  }) =>
      _AutoBatchConfig(
        headers: headers,
        columnLettersByHeader: columnLettersByHeader,
        keyHeader: keyHeader,
        matchByKey: matchByKey,
        autoCameraOn: autoCameraOn,
        savedCount: savedCount ?? this.savedCount,
        lastSavedSummary:
            clearLastSaved ? null : (lastSavedSummary ?? this.lastSavedSummary),
        lastSavedResult:
            clearLastSaved ? null : (lastSavedResult ?? this.lastSavedResult),
      );
}

class _QueuedBatchScan {
  String rowKey;
  String rowLabel;
  final String rawOcrText;
  String confirmedValue;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;
  final Uint8List croppedProofBytes;
  final String? barcodeValue;

  _QueuedBatchScan({
    required this.rowKey,
    required this.rowLabel,
    required this.rawOcrText,
    required this.confirmedValue,
    required this.digitConfidences,
    required this.overallConfidence,
    required this.croppedProofBytes,
    this.barcodeValue,
  });
}

class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen>
    with WidgetsBindingObserver {
  CameraController? _cameraController;
  AppPermissionStatus _permissionStatus = AppPermissionStatus.granted;
  bool _cameraInitializing = false;
  bool _cameraReady = false;
  bool _flashOn = false;
  bool _darkHallMode = false;
  bool _numbersOnlyMode = false;
  bool _autoCapture = false;
  bool _rapidBatchMode = false;
  bool _isProcessing = false;
  bool _isOverlayOpen = false;
  String? _autoStatusMessage;
  bool _autoStatusIsSuccess = false;
  String? _lastAutoSavedSignature;
  String? _lastAutoTableSignature;
  double _zoomLevel = 1.0;
  double _maxZoom = 1.0;
  Offset? _focusPointNormalized;
  Timer? _focusIndicatorTimer;
  Timer? _autoCaptureTimer;
  _AutoBatchConfig? _autoBatchConfig;
  String? _batchProgressLabel;
  final List<_QueuedBatchScan> _batchQueue = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final settings = ref.read(appSettingsProvider);
    _darkHallMode = settings.darkHallDefault;
    _autoCapture = settings.autoCaptureDefault;
    if (_autoCapture) {
      _autoStatusMessage = 'Auto Convert ON • Align inside frame';
      _startAutoCaptureTimer();
    }
    if (!ref.read(authProvider).isAppLocked) {
      _initCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusIndicatorTimer?.cancel();
    _autoCaptureTimer?.cancel();
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _autoCaptureTimer?.cancel();
      if (controller != null) {
        _cameraController = null;
        _cameraReady = false;
        _flashOn = false;
        controller.dispose();
        if (mounted) setState(() {});
      }
    } else if (state == AppLifecycleState.resumed) {
      if (!ref.read(authProvider).isAppLocked &&
          _cameraController == null &&
          !_isProcessing) {
        _initCamera();
      }
      if (_autoCapture) {
        _startAutoCaptureTimer();
      }
    }
  }

  Future<void> _initCamera() async {
    if (ref.read(authProvider).isAppLocked) return;
    if (mounted) setState(() => _cameraInitializing = true);
    final perm =
        await ref.read(permissionServiceProvider).ensureCameraPermission();
    if (!mounted) return;
    if (perm != AppPermissionStatus.granted) {
      setState(() {
        _permissionStatus = perm;
        _cameraInitializing = false;
        _cameraReady = false;
      });
      return;
    }

    try {
      final cameras = await availableCameras().timeout(
        const Duration(seconds: 2),
      );
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _cameraInitializing = false;
            _cameraReady = false;
          });
        }
        return;
      }
      final backCam = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        backCam,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      unawaited(controller.setFocusMode(FocusMode.auto).catchError((_) {}));
      final maxZoom = await controller.getMaxZoomLevel().catchError((_) => 1.0);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _cameraController = controller;
        _cameraReady = true;
        _cameraInitializing = false;
        _permissionStatus = AppPermissionStatus.granted;
        _maxZoom = maxZoom;
        _zoomLevel = 1.0;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _cameraReady = false;
          _cameraInitializing = false;
        });
      }
    }
  }

  Future<void> _toggleFlash() async {
    if (!_cameraReady || _cameraController == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera is not active for flash.')),
        );
      }
      return;
    }
    HapticFeedback.selectionClick();
    final next = !_flashOn;
    setState(() => _flashOn = next);
    try {
      await _cameraController?.setFlashMode(
        next ? FlashMode.torch : FlashMode.off,
      );
    } catch (_) {}
  }

  Future<void> _cycleZoom() async {
    if (!_cameraReady || _cameraController == null || _maxZoom < 1.4) return;
    HapticFeedback.selectionClick();
    final next = _zoomLevel < 1.4
        ? 1.5.clamp(1.0, _maxZoom)
        : (_zoomLevel < 1.9 && _maxZoom >= 2.0 ? 2.0 : 1.0);
    setState(() => _zoomLevel = next);
    try {
      await _cameraController!.setZoomLevel(next);
    } catch (_) {}
  }

  Future<void> _onTapToFocus(TapDownDetails details, BoxConstraints box) async {
    if (!_cameraReady || _cameraController == null) return;
    final dx = (details.localPosition.dx / box.maxWidth).clamp(0.0, 1.0);
    final dy = (details.localPosition.dy / box.maxHeight).clamp(0.0, 1.0);
    setState(() => _focusPointNormalized = Offset(dx, dy));
    _focusIndicatorTimer?.cancel();
    _focusIndicatorTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _focusPointNormalized = null);
    });
    try {
      await _cameraController!.setFocusPoint(Offset(dx, dy));
      await _cameraController!.setExposurePoint(Offset(dx, dy));
    } catch (_) {}
  }

  void _startAutoCaptureTimer() {
    _autoCaptureTimer?.cancel();
    _autoCaptureTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      if (!_isProcessing && !_isOverlayOpen && mounted && _cameraReady) {
        _captureAndProcess(fromAutoCapture: true);
      }
    });
  }

  void _toggleAutoCapture() {
    HapticFeedback.selectionClick();
    final next = !_autoCapture;
    final session = ref.read(workspaceProvider).activeSession;
    final col = session?.targetColumn ?? 'C';
    setState(() {
      _autoCapture = next;
      if (next) {
        _rapidBatchMode = false;
        _lastAutoSavedSignature = null;
        _lastAutoTableSignature = null;
        _autoStatusIsSuccess = false;
        _autoStatusMessage = _autoBatchConfig != null
            ? 'Auto Booklet ON (${_autoBatchConfig!.headers.join(', ')}) • Hold next booklet'
            : 'Auto Convert ON (Col $col) • Point at sheet';
      } else {
        _autoStatusMessage = null;
        _autoStatusIsSuccess = false;
      }
    });
    if (next) {
      _startAutoCaptureTimer();
    } else {
      _autoCaptureTimer?.cancel();
    }
  }

  Future<void> _captureAndProcess({
    Uint8List? overrideBytes,
    String? sourcePath,
    bool isSample = false,
    bool fromAutoCapture = false,
    bool fromUploadedImage = false,
  }) async {
    if (_isProcessing) return;

    var ws = ref.read(workspaceProvider);
    if (ws.activeSession == null) {
      await ref.read(workspaceProvider.notifier).loadAll();
      ws = ref.read(workspaceProvider);
    }
    final session = ws.activeSession;
    if (session == null) {
      if (mounted && !fromAutoCapture) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select or create a sheet first.'),
          ),
        );
      }
      return;
    }

    setState(() => _isProcessing = true);
    if (!fromAutoCapture) {
      HapticFeedback.mediumImpact();
    }

    final mode = session.mode;
    final user = ref.read(authProvider).user;
    final settings = ref.read(appSettingsProvider);
    final autoSaveMode = fromAutoCapture ||
        (_autoCapture && isSample) ||
        settings.skipPopupQuickConvert ||
        _autoBatchConfig != null;

    try {
      if (autoSaveMode && !ws.canEditFor(user)) {
        _autoCaptureTimer?.cancel();
        if (mounted) {
          setState(() {
            _autoCapture = false;
            _autoStatusIsSuccess = false;
            _autoStatusMessage =
                ws.activeSheetPolicy?.editDeniedReason(user) ??
                    'Sheet is locked (View Only)';
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppTheme.warning,
              content: Text(_autoStatusMessage!),
            ),
          );
        }
        return;
      }

      Uint8List rawBytes;
      var resolvedSourcePath = sourcePath;
      if (overrideBytes != null) {
        rawBytes = overrideBytes;
      } else if (_cameraReady && _cameraController != null) {
        final shot = await _cameraController!.takePicture();
        resolvedSourcePath = shot.path;
        rawBytes = await File(shot.path).readAsBytes();
      } else {
        if (mounted && !fromAutoCapture) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Camera not active. Pick an image from Gallery or tap Test Sample.',
              ),
            ),
          );
        }
        return;
      }

      final effectiveSelectedArea = fromUploadedImage
          ? const NormalizedRect(left: 0.0, top: 0.0, width: 1.0, height: 1.0)
          : ws.selectedArea;
      ProcessedScanImage? processedCache;
      Future<ProcessedScanImage> ensureProcessed({bool fastMode = false}) async {
        if (processedCache != null &&
            (fastMode || processedCache!.ocrPaperBytes != null)) {
          return processedCache!;
        }
        processedCache = await ref
            .read(imageProcessingServiceProvider)
            .processForOcr(
              sourceBytes: rawBytes,
              selectedArea: effectiveSelectedArea,
              autoFixLowLight: settings.autoFixLowLight,
              autoSharpen: true,
              autoDeskew: true,
              fastMode: fastMode,
            );
        return processedCache!;
      }

      // Skip eager Dart JPEG decode/re-encode whenever the selected box covers the full frame;
      // ML Kit + ImageProcessing fastMode bypass both read dimensions straight from headers in <0.1ms.
      final isFullFrameArea = effectiveSelectedArea.left <= 0.03 &&
          effectiveSelectedArea.top <= 0.03 &&
          effectiveSelectedArea.width >= 0.94 &&
          effectiveSelectedArea.height >= 0.94;
      final useLazyFast = fromUploadedImage || isFullFrameArea;
      var processed = useLazyFast
          ? null
          : await ensureProcessed(fastMode: true);
      final numbersOnlyMode =
          _numbersOnlyMode || session.valueType == ColumnValueType.number;

      if (mode == ScanMode.table) {
        DetectedTableGrid finalGrid;
        if (isSample) {
          finalGrid = TableDetectorService.defaultSampleGrid();
        } else {
          final ocrSvc = ref.read(ocrServiceProvider);
          final detector = ref.read(tableDetectorServiceProvider);
          final croppedOrRaw = useLazyFast
              ? rawBytes
              : (processed ?? await ensureProcessed(fastMode: true))
                  .croppedRegionBytes;

          // Local-first parallel Pass 1: native ML Kit + divider scan overlap concurrently.
          var grid1 = await _extractLocalTableFast(
            croppedOrRaw,
            ocrSvc: ocrSvc,
            detector: detector,
            preProcessed: !useLazyFast,
            sourceFilePath: useLazyFast ? resolvedSourcePath : null,
          );
          if (grid1 == null && croppedOrRaw != rawBytes) {
            grid1 = await _extractLocalTableFast(
              rawBytes,
              ocrSvc: ocrSvc,
              detector: detector,
              sourceFilePath: resolvedSourcePath,
            );
          }

          final pass1Good = grid1 != null &&
              TableDetectorService.isCoherentTableGrid(grid1) &&
              grid1.cells.isNotEmpty &&
              (fromUploadedImage ||
                  settings.skipPopupQuickConvert ||
                  ((grid1.cells.length >= 2 || _avgGridConfidence(grid1) >= 0.72) &&
                      _avgGridConfidence(grid1) >= 0.68 &&
                      !TableDetectorService.isLikelyGarbledOrSparseOcr(grid1)));

          if (pass1Good) {
            finalGrid = grid1;
          } else if (fromAutoCapture) {
            // Keep Auto Scan super responsive: skip slow Cloud AI & heavy passes on blurry/moving frames.
            if (mounted) {
              setState(() {
                _autoStatusIsSuccess = false;
                _autoStatusMessage = 'Hold steady over the table...';
              });
            }
            return;
          } else {
            // Only escalate to Cloud AI or heavy Paper Normalization on manual shutter when Pass 1 was weak.
            DetectedTableGrid? aiGrid;
            if (settings.useAiVisionOcr) {
              final aiSvc = ref.read(aiVisionOcrServiceProvider);
              if (await aiSvc.hasConfiguredApiKey()) {
                try {
                  final candidate = await aiSvc.extractStructuredTableWithAi(
                    imageBytes: croppedOrRaw,
                    hintContext: ws.excelPreview?.headers.join(', '),
                  );
                  if (candidate.cells
                      .any((r) => r.any((c) => c.trim().isNotEmpty))) {
                    aiGrid = candidate;
                  }
                } catch (_) {
                  aiGrid = null;
                }
              }
            }

            if (aiGrid != null) {
              finalGrid = aiGrid;
            } else {
              processed = await ensureProcessed(fastMode: false);
              final paperNormalized = processed.bestOcrBytes;
              final grid2 = await _extractLocalTableFast(
                paperNormalized,
                ocrSvc: ocrSvc,
                detector: detector,
                preProcessed: true,
              );

              if (grid1 != null && grid2 != null) {
                final s1 = TableDetectorService.scoreTableGridQuality(grid1);
                final s2 = TableDetectorService.scoreTableGridQuality(grid2);
                finalGrid = s2 >= s1 ? grid2 : grid1;
              } else if (grid2 != null) {
                finalGrid = grid2;
              } else if (grid1 != null) {
                finalGrid = grid1;
              } else {
                finalGrid = await detector.detectTableGridWithOcr(
                  rawBytes,
                  ocrElements: const [],
                );
              }
            }
          }

          if (!TableDetectorService.isCoherentTableGrid(finalGrid)) {
            processed ??= await ensureProcessed(fastMode: false);
            final paperNormalized = processed.bestOcrBytes;
            OcrRecognitionResult? fallbackOcr;
            try {
              fallbackOcr = await ocrSvc.recognizeFromBytes(
                imageBytes: paperNormalized,
                valueType: session.valueType,
                isPreProcessed: true,
                includeBarcode: false,
              );
              if (fallbackOcr.rawText.trim().isEmpty &&
                  fallbackOcr.extractedLines.isEmpty) {
                fallbackOcr = await ocrSvc.recognizeFromBytes(
                  imageBytes: rawBytes,
                  valueType: session.valueType,
                );
              }
            } catch (_) {
              fallbackOcr = null;
            }
            if (fallbackOcr != null &&
                (fallbackOcr.extractedLines.isNotEmpty ||
                    fallbackOcr.extractedKeyValues.isNotEmpty ||
                    fallbackOcr.filteredValue.trim().isNotEmpty)) {
              final structured = numbersOnlyMode
                  ? TableDetectorService.buildNumbersGridFromText(
                      fallbackOcr.rawText,
                    )
                  : TableDetectorService.buildStructuredGridFromOcrResult(
                      fallbackOcr,
                    );
              if (structured.cells
                  .any((r) => r.any((c) => c.trim().isNotEmpty))) {
                finalGrid = structured;
              }
            }
          }

          finalGrid = TableDetectorService.predictSemanticHeadersAndRelations(
            finalGrid,
          );
          if (numbersOnlyMode && autoSaveMode) {
            finalGrid = TableDetectorService.toNumbersOnlyGrid(finalGrid);
          }

          final hasAnyExtractedCell = finalGrid.cells
              .any((r) => r.any((c) => c.trim().isNotEmpty));
          if (!hasAnyExtractedCell && !fromAutoCapture) {
            if (mounted) {
              setState(() => _isProcessing = false);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  backgroundColor: AppTheme.warning,
                  content: Text(
                    'No readable text detected in this image. Try a sharper image.',
                  ),
                ),
              );
            }
            return;
          }
        }

        if (autoSaveMode && _canAutoSaveTableGrid(finalGrid)) {
          if (_autoBatchConfig != null) {
            finalGrid = TableDetectorService.filterGridColumnsForHeaders(
              grid: finalGrid,
              targetHeaders: _autoBatchConfig!.headers,
            );
          }
          final tableSig = finalGrid.cells.map((r) => r.join('|')).join('\n');
          if (tableSig == _lastAutoTableSignature && fromAutoCapture) {
            if (mounted) {
              setState(() {
                _autoStatusIsSuccess = false;
                _autoStatusMessage = 'Already converted — align next page';
              });
            }
            return;
          }
          var targetSheetOverride = session.sheetName;
          final existingPreview = ws.excelPreview;
          if (_autoBatchConfig == null &&
              existingPreview != null &&
              _hasHeaderMismatchForAutoSave(existingPreview, finalGrid)) {
            final newTab = _nextCleanTabName(
              existingPreview,
              finalGrid.detectedHeaders,
            );
            final newHeaders = [
              for (var c = 0; c < finalGrid.colCount; c++)
                c < finalGrid.detectedHeaders.length &&
                        finalGrid.detectedHeaders[c].trim().isNotEmpty
                    ? finalGrid.detectedHeaders[c].trim()
                    : 'Col ${c + 1}',
            ];
            final updatedPreview = await ref
                .read(workspaceProvider.notifier)
                .addSheetTabAndSelect(tabName: newTab, headers: newHeaders);
            targetSheetOverride = updatedPreview.activeSheet;
          }
          final colTypes = TableDetectorService.inferColumnTypes(finalGrid);
          final cfg = _autoBatchConfig;
          final mapping = <int, ColumnRule>{
            for (var c = 0; c < finalGrid.colCount; c++)
              c: ColumnRule(
                excelColumnLetter: () {
                  final headerName = c < finalGrid.detectedHeaders.length
                      ? finalGrid.detectedHeaders[c]
                      : 'Col ${c + 1}';
                  if (cfg != null) {
                    final mappedLetter = cfg.columnLettersByHeader[headerName] ??
                        cfg.columnLettersByHeader.entries
                            .cast<MapEntry<String, String>?>()
                            .firstWhere(
                              (e) =>
                                  e != null &&
                                  e.key.trim().toLowerCase() ==
                                      headerName.trim().toLowerCase(),
                              orElse: () => null,
                            )
                            ?.value;
                    if (mappedLetter != null && mappedLetter.trim().isNotEmpty) {
                      return mappedLetter.trim().toUpperCase();
                    }
                  }
                  return ExcelService.indexToColumnLetter(c);
                }(),
                headerName: c < finalGrid.detectedHeaders.length
                    ? finalGrid.detectedHeaders[c]
                    : 'Col ${c + 1}',
                valueType: c < colTypes.length ? colTypes[c] : ColumnValueType.text,
              ),
          };
          int? keyColIdx;
          if (cfg?.matchByKey ?? false) {
            final idx = finalGrid.detectedHeaders.indexWhere(
              (h) => h.trim().toLowerCase() == cfg!.keyHeader.trim().toLowerCase(),
            );
            keyColIdx = idx >= 0 ? idx : 0;
          }
          final written = await ref
              .read(workspaceProvider.notifier)
              .saveTableGridToExcel(
                grid: finalGrid,
                columnMapping: mapping,
                keyColIndex: keyColIdx,
                matchExistingByKey: _autoBatchConfig?.matchByKey ?? false,
                overrideSheetName: targetSheetOverride,
              );
          _lastAutoTableSignature = tableSig;
          HapticFeedback.heavyImpact();
          if (mounted) {
            setState(() {
              if (_autoBatchConfig != null) {
                _autoBatchConfig = _autoBatchConfig!.copyWith(
                  savedCount: _autoBatchConfig!.savedCount + written,
                  lastSavedSummary: '$written rows → $targetSheetOverride',
                );
              }
              _autoStatusIsSuccess = true;
              _autoStatusMessage =
                  'Saved $written rows to $targetSheetOverride ✓';
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                backgroundColor: AppTheme.accent,
                content: Text('Saved $written rows straight to Excel!'),
              ),
            );
          }
          return;
        }

        if (!mounted) return;
        setState(() => _isProcessing = false);
        _isOverlayOpen = true;
        try {
          await showScanToSheetPopup(
            context,
            tableGrid: finalGrid,
            proofBytes: fromUploadedImage
                ? rawBytes
                : (processed?.croppedRegionBytes ?? rawBytes),
            sourceImageBytes: rawBytes,
            initialNumbersOnly: numbersOnlyMode,
          );
        } finally {
          _isOverlayOpen = false;
        }
        return;
      }

      // Form / Text / Single Value OCR (local-first parallel path)
      final correctionsFuture = ref
          .read(storageRepositoryProvider)
          .getOcrCorrections(user?.id ?? 'USR-LOCAL-01');
      final knownKeys = <String>{
        ...?ws.excelPreview?.keyToRowIndex.keys,
      };

      final primaryOcrBytes = useLazyFast
          ? rawBytes
          : (processed ?? await ensureProcessed(fastMode: true))
              .croppedRegionBytes;
      final proofBytes = primaryOcrBytes;

      OcrRecognitionResult? ocr;
      var bestOcrBytesUsed = primaryOcrBytes;
      final ocrSvc = ref.read(ocrServiceProvider);
      final effectiveType =
          numbersOnlyMode ? ColumnValueType.number : session.valueType;

      try {
        final (firstRaw, corrections) = await (
          ocrSvc.recognizeFromBytes(
            imageBytes: primaryOcrBytes,
            valueType: effectiveType,
            knownKeys: knownKeys,
            isPreProcessed: !useLazyFast,
            sourceFilePath: useLazyFast ? resolvedSourcePath : null,
          ),
          correctionsFuture,
        ).wait;

        var firstOcr = corrections.isEmpty
            ? firstRaw
            : ocrSvc.interpretRecognizedText(
                rawText: firstRaw.rawText,
                barcodeValue: firstRaw.detectedBarcode,
                valueType: effectiveType,
                ocrCorrections: corrections,
                knownKeys: knownKeys,
                mlConfidence: firstRaw.overallConfidence,
                positionedElements: firstRaw.positionedElements,
              );

        final localLooksGood = firstOcr.rawText.trim().isNotEmpty &&
            !TableDetectorService.isLikelyGarbledRawText(firstOcr.rawText) &&
            (fromUploadedImage ||
                settings.skipPopupQuickConvert ||
                firstOcr.overallConfidence >= 0.68);

        if (!localLooksGood) {
          if (fromAutoCapture) {
            if (mounted) {
              setState(() {
                _autoStatusIsSuccess = false;
                _autoStatusMessage = 'Align text cleanly inside frame...';
              });
            }
            return;
          }
          if (!isSample &&
              mode != ScanMode.singleValue &&
              settings.useAiVisionOcr) {
            final aiSvc = ref.read(aiVisionOcrServiceProvider);
            if (await aiSvc.hasConfiguredApiKey()) {
              try {
                final aiGrid = await aiSvc.extractStructuredTableWithAi(
                  imageBytes: primaryOcrBytes,
                  hintContext: ws.excelPreview?.headers.join(', '),
                );
                if (aiGrid.cells.any((r) => r.any((c) => c.trim().isNotEmpty))) {
                  ocr = AiVisionOcrService.gridToOcrResult(aiGrid);
                }
              } catch (_) {}
            }
          }

          if (ocr == null) {
            processed = await ensureProcessed(fastMode: false);
            try {
              final paperOcr = await ocrSvc.recognizeFromBytes(
                imageBytes: processed.bestOcrBytes,
                valueType: effectiveType,
                ocrCorrections: corrections,
                knownKeys: knownKeys,
                isPreProcessed: true,
                includeBarcode: false,
              );
              if (_scoreOcrTextQuality(paperOcr) >
                  _scoreOcrTextQuality(firstOcr)) {
                firstOcr = paperOcr;
                bestOcrBytesUsed = processed.bestOcrBytes;
              }
            } catch (_) {}
            if (firstOcr.filteredValue.isEmpty && firstOcr.rawText.isEmpty) {
              final fallbackBytes = primaryOcrBytes == rawBytes
                  ? processed.enhancedBytes
                  : rawBytes;
              final fullPageOcr = await ocrSvc.recognizeFromBytes(
                imageBytes: fallbackBytes,
                valueType: effectiveType,
                ocrCorrections: corrections,
                knownKeys: knownKeys,
                isPreProcessed: fallbackBytes != rawBytes,
              );
              if (fullPageOcr.filteredValue.isNotEmpty ||
                  fullPageOcr.rawText.isNotEmpty) {
                firstOcr = fullPageOcr;
                bestOcrBytesUsed = fallbackBytes;
              }
            }
          }
        }
        ocr ??= firstOcr;
      } catch (_) {
        ocr = null;
      }

      if (ocr == null || (ocr.filteredValue.isEmpty && ocr.rawText.isEmpty)) {
        if (isSample) {
          ocr = _sampleOcrFallback();
        } else if (fromAutoCapture) {
          if (mounted) {
            setState(() {
              _autoStatusIsSuccess = false;
              _autoStatusMessage = 'Scanning... align document inside box';
            });
          }
          return;
        } else {
          ocr = const OcrRecognitionResult(
            rawText: '',
            filteredValue: '',
            digitConfidences: [],
            overallConfidence: 0.0,
          );
        }
      }

      final rowKey = ocr.detectedKey ?? '';
      final rowLabel = ocr.detectedLabel ?? '';
      final barcode = ocr.detectedBarcode;

      if (!mounted) return;
      setState(() => _isProcessing = false);

      if (autoSaveMode && !_rapidBatchMode) {
        if (_autoBatchConfig != null) {
          final cfg = _autoBatchConfig!;
          final mapped = TableDetectorService.extractConfiguredColumnsFromOcr(
            ocr: ocr,
            targetHeaders: cfg.headers,
            columnLettersByHeader: cfg.columnLettersByHeader,
          );
          final missingHeaders = <String>[];
          for (var i = 0; i < cfg.headers.length; i++) {
            final colLetter = cfg.columnLetterFor(i);
            if ((mapped[colLetter] ?? '').trim().isEmpty) {
              missingHeaders.add(cfg.headers[i]);
            }
          }

          if (missingHeaders.isNotEmpty) {
            if (fromAutoCapture) {
              if (mounted) {
                setState(() {
                  _autoStatusIsSuccess = false;
                  _autoStatusMessage = mapped.isEmpty
                      ? 'Hold booklet inside frame (${cfg.headers.join(', ')})...'
                      : 'Need ${missingHeaders.join(' & ')} — hold steady...';
                });
              }
              return;
            }
            // On manual capture with missing fields, let user quickly confirm/fill in popup
            // unless we extracted at least one field on a sample test.
            if (!isSample && mapped.length < cfg.headers.length) {
              // Fall through to ScanToSheetPopup below so nothing is lost.
            }
          }

          if (mapped.isNotEmpty && (missingHeaders.isEmpty || isSample)) {
            final keyColLetter = cfg.keyColumnLetter;
            final resolvedRowKey = (mapped[keyColLetter] ?? '').trim().isNotEmpty
                ? mapped[keyColLetter]!.trim()
                : rowKey;
            final nameIdx = cfg.headers.indexWhere((h) {
              final l = h.toLowerCase();
              return l.contains('name') || l.contains('student');
            });
            final resolvedRowLabel = nameIdx >= 0
                ? (mapped[cfg.columnLetterFor(nameIdx)] ?? rowLabel)
                : rowLabel;

            final orderedValues = [
              for (var i = 0; i < cfg.headers.length; i++)
                (mapped[cfg.columnLetterFor(i)] ?? '').trim(),
            ];
            final orderedSig = [
              for (var i = 0; i < cfg.headers.length; i++)
                '${cfg.columnLetterFor(i)}:${orderedValues[i].toUpperCase()}',
            ].join('|');

            if (fromAutoCapture && orderedSig == _lastAutoSavedSignature) {
              if (mounted) {
                setState(() {
                  _autoStatusIsSuccess = true;
                  final displayKey =
                      resolvedRowKey.isNotEmpty ? resolvedRowKey : 'booklet';
                  _autoStatusMessage =
                      'Saved $displayKey ✓ — Show next booklet';
                });
              }
              return;
            }

            final headerMap = <String, String>{
              for (var i = 0; i < cfg.headers.length; i++)
                cfg.columnLetterFor(i): cfg.headers[i],
            };
            final colTypes = <String, ColumnValueType>{
              for (final e in mapped.entries)
                e.key: double.tryParse(e.value) != null
                    ? ColumnValueType.number
                    : ColumnValueType.text,
            };
            final summaryText =
                orderedValues.where((v) => v.isNotEmpty).join(' → ');
            final saved =
                await ref.read(workspaceProvider.notifier).convertScanToSheet(
                      rowKey: resolvedRowKey,
                      rowLabel: resolvedRowLabel,
                      rawOcrText: ocr.rawText,
                      confirmedValue: orderedValues.lastWhere(
                        (v) => v.isNotEmpty,
                        orElse: () => mapped.values.last,
                      ),
                      digitConfidences: ocr.digitConfidences,
                      overallConfidence: ocr.overallConfidence,
                      croppedProofBytes: proofBytes,
                      barcodeValue: barcode,
                      overrideKeyColumn: keyColLetter,
                      multiColumnValues: mapped,
                      multiColumnHeaders: headerMap,
                      multiColumnTypes: colTypes,
                      matchByKey: cfg.matchByKey,
                    );
            _lastAutoSavedSignature = orderedSig;
            HapticFeedback.heavyImpact();
            if (settings.autoVoiceConfirm) {
              ref.read(ttsVoiceServiceProvider).speakConfirmation(
                    label: resolvedRowKey.isNotEmpty
                        ? resolvedRowKey
                        : resolvedRowLabel,
                    value: orderedValues.lastWhere(
                      (v) => v.isNotEmpty,
                      orElse: () => summaryText,
                    ),
                    languageCode: ref.read(localeProvider).languageCode,
                  );
            }
            if (mounted) {
              final nextCount = cfg.savedCount + 1;
              setState(() {
                _autoBatchConfig = cfg.copyWith(
                  savedCount: nextCount,
                  lastSavedSummary: summaryText,
                  lastSavedResult: saved,
                );
                _autoStatusIsSuccess = true;
                _autoStatusMessage = 'Saved #$nextCount: $summaryText ✓';
              });
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  behavior: SnackBarBehavior.floating,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 102),
                  duration: const Duration(seconds: 2),
                  backgroundColor: AppTheme.accent,
                  content: Text(
                    'Saved #$nextCount: $summaryText',
                  ),
                  action: SnackBarAction(
                    label: 'Undo',
                    textColor: Colors.white,
                    onPressed: () {
                      ref
                          .read(workspaceProvider.notifier)
                          .deleteResultAndUndo(saved);
                      _lastAutoSavedSignature = null;
                      if (mounted && _autoBatchConfig != null) {
                        setState(() {
                          final prevCount = _autoBatchConfig!.savedCount;
                          _autoBatchConfig = _autoBatchConfig!.copyWith(
                            savedCount: prevCount > 0 ? prevCount - 1 : 0,
                            clearLastSaved: true,
                          );
                        });
                      }
                    },
                  ),
                ),
              );
            }
            return;
          }
          // If manual capture fell through due to missing fields, continue to popup.
          if (fromAutoCapture) return;
        }

        final validationOutcome =
            ref.read(validationEngineProvider).validateValue(
                  rawValue: ocr.filteredValue,
                  valueType: session.valueType,
                  alreadyScannedKeys: knownKeys,
                );
        final sig = '${rowKey.toUpperCase()}|${validationOutcome.normalizedValue}';

        if (fromAutoCapture && sig == _lastAutoSavedSignature) {
          if (mounted) {
            setState(() {
              _autoStatusIsSuccess = false;
              _autoStatusMessage = 'Already saved — align next item';
            });
          }
          return;
        }

        if (validationOutcome.isValid) {
          final saved =
              await ref.read(workspaceProvider.notifier).convertScanToSheet(
                    rowKey: rowKey,
                    rowLabel: rowLabel,
                    rawOcrText: ocr.rawText,
                    confirmedValue: validationOutcome.normalizedValue,
                    digitConfidences: ocr.digitConfidences,
                    overallConfidence: ocr.overallConfidence,
                    croppedProofBytes: proofBytes,
                    barcodeValue: barcode,
                  );
          _lastAutoSavedSignature = sig;
          HapticFeedback.heavyImpact();
          if (settings.autoVoiceConfirm) {
            ref.read(ttsVoiceServiceProvider).speakConfirmation(
                  label: rowLabel.isNotEmpty ? rowLabel : rowKey,
                  value: validationOutcome.normalizedValue,
                  languageCode: ref.read(localeProvider).languageCode,
                );
          }
          if (mounted) {
            final col = session.targetColumn;
            setState(() {
              _autoStatusIsSuccess = true;
              _autoStatusMessage =
                  'Saved ${validationOutcome.normalizedValue} to Col $col ✓';
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                behavior: SnackBarBehavior.floating,
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 102),
                duration: const Duration(seconds: 3),
                backgroundColor: AppTheme.accent,
                content: Text(
                  'Converted "${validationOutcome.normalizedValue}" to Col $col',
                ),
                action: SnackBarAction(
                  label: 'Undo',
                  textColor: Colors.white,
                  onPressed: () {
                    ref
                        .read(workspaceProvider.notifier)
                        .deleteResultAndUndo(saved);
                    _lastAutoSavedSignature = null;
                  },
                ),
              ),
            );
          }
          return;
        }
      }

      if (_rapidBatchMode) {
        setState(() {
          _batchQueue.add(
            _QueuedBatchScan(
              rowKey: rowKey.isNotEmpty
                  ? rowKey
                  : 'ITEM-${_batchQueue.length + 1}',
              rowLabel: rowLabel,
              rawOcrText: ocr!.rawText,
              confirmedValue: ocr.filteredValue.isNotEmpty
                  ? ocr.filteredValue
                  : ocr.rawText,
              digitConfidences: ocr.digitConfidences,
              overallConfidence: ocr.overallConfidence,
              croppedProofBytes: proofBytes,
              barcodeValue: barcode,
            ),
          );
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              'Queued "${_batchQueue.last.confirmedValue}" (${_batchQueue.length} in batch)',
            ),
          ),
        );
        return;
      }

      DetectedTableGrid? detectedGrid;
      if (!isSample && !autoSaveMode && session.mode != ScanMode.singleValue) {
        if (ocr.receiptData != null && ocr.receiptData!.items.isNotEmpty) {
          detectedGrid = TableDetectorService.buildGridFromReceipt(
            ocr.receiptData!,
          );
        } else if (numbersOnlyMode ||
            ocr.extractedLines.length >= 2 ||
            ocr.extractedKeyValues.length < 2) {
          try {
            final detector = ref.read(tableDetectorServiceProvider);
            // Reuse element boxes from the single ML Kit call instead of running ML Kit again.
            final elems = ocr.positionedElements.isNotEmpty
                ? ocr.positionedElements
                : await ref
                    .read(ocrServiceProvider)
                    .recognizeTableElementsFromBytes(
                      bestOcrBytesUsed,
                      isPreProcessed: bestOcrBytesUsed != rawBytes,
                    );
            final bestCandidate = elems.isNotEmpty
                ? await detector.detectTableGridWithOcr(
                    bestOcrBytesUsed,
                    ocrElements: elems,
                  )
                : null;
            // Use spatial table grid if it has >=2 columns and isn't purely a single-record Key: Value form.
            final isPureFormKv = ocr.extractedKeyValues.length >= 3 &&
                (bestCandidate?.colCount ?? 0) == 2 &&
                ocr.extractedLines.every((l) => l.contains(':'));
            if (bestCandidate != null &&
                bestCandidate.colCount >= 2 &&
                !isPureFormKv &&
                TableDetectorService.isCoherentTableGrid(bestCandidate)) {
              detectedGrid = TableDetectorService.predictSemanticHeadersAndRelations(
                bestCandidate,
              );
            } else if (!isPureFormKv) {
              final hasDelimitedTableLines = ocr.extractedLines
                      .where((l) => l.contains('\t') || l.contains('|'))
                      .length >=
                  2;
              if (hasDelimitedTableLines) {
                final structured =
                    TableDetectorService.buildStructuredGridFromOcrResult(ocr);
                if (structured.colCount >= 2 &&
                    TableDetectorService.isCoherentTableGrid(structured)) {
                  detectedGrid = structured;
                }
              }
            }
          } catch (_) {
            detectedGrid = null;
          }

          if (detectedGrid == null &&
              (numbersOnlyMode ||
                  OcrService.extractCleanNumbers(ocr.rawText).length >= 3)) {
            final numsGrid =
                TableDetectorService.buildNumbersGridFromText(ocr.rawText);
            if (numsGrid.cells.isNotEmpty) {
              detectedGrid = numsGrid;
            }
          }
        }
      }

      if (!mounted) return;
      _isOverlayOpen = true;
      try {
        await showScanToSheetPopup(
          context,
          ocrResult: ocr,
          tableGrid: detectedGrid,
          proofBytes: proofBytes,
          sourceImageBytes: rawBytes,
          initialNumbersOnly: numbersOnlyMode,
        );
      } finally {
        _isOverlayOpen = false;
      }
    } catch (e) {
      if (mounted && !fromAutoCapture) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.danger,
            content: Text('Could not process image: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  double _avgGridConfidence(DetectedTableGrid grid) {
    var sum = 0.0;
    var count = 0;
    for (final row in grid.cellConfidences) {
      for (final c in row) {
        sum += c;
        count++;
      }
    }
    return count == 0 ? 0.0 : sum / count;
  }

  double _scoreOcrTextQuality(OcrRecognitionResult res) {
    if (res.rawText.trim().isEmpty && res.filteredValue.trim().isEmpty) {
      return -10.0;
    }
    var score = 0.0;
    score += OcrService.extractCleanNumbers(res.rawText).length * 3.0;
    score += res.extractedKeyValues.length * 2.5;
    final words = res.rawText
        .split(RegExp(r'\s+'))
        .where((w) => RegExp(r'[\u0B80-\u0BFFA-Za-z]{2,}').hasMatch(w))
        .length;
    score += words * 1.2;
    if (TableDetectorService.isLikelyGarbledRawText(res.rawText)) {
      score -= 6.0;
    }
    score += res.overallConfidence * 2.0;
    return score;
  }

  bool _hasHeaderMismatchForAutoSave(
    ExcelWorkbookPreview preview,
    DetectedTableGrid grid,
  ) {
    if (preview.totalDataRows == 0) return false;
    final existingHeaders = preview.headers
        .where((h) => h.trim().isNotEmpty)
        .map((h) => h.trim().toLowerCase())
        .toList();
    if (existingHeaders.isEmpty) return false;
    final scannedHeaders = grid.detectedHeaders
        .where((h) => h.trim().isNotEmpty)
        .map((h) => h.trim().toLowerCase())
        .toList();
    if (scannedHeaders.isEmpty) return false;

    bool isGeneric(String h) =>
        RegExp(r'^col(?:umn)?\s*[a-z0-9]+$').hasMatch(h) ||
        const {'value', 'notes', 'details', 'label', 'item'}.contains(h);

    var compatible = 0;
    var mismatch = 0;
    final checkCount = scannedHeaders.length < existingHeaders.length
        ? scannedHeaders.length
        : existingHeaders.length;
    for (var i = 0; i < checkCount; i++) {
      final a = existingHeaders[i];
      final b = scannedHeaders[i];
      if (isGeneric(a) || isGeneric(b)) continue;
      final wordsA = a.split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 2).toSet();
      final wordsB = b.split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 2).toSet();
      if (a == b || a.contains(b) || b.contains(a) || wordsA.intersection(wordsB).isNotEmpty) {
        compatible++;
      } else {
        mismatch++;
      }
    }
    return mismatch > 0 && mismatch >= compatible;
  }

  String _nextCleanTabName(
    ExcelWorkbookPreview preview,
    List<String> detectedHeaders,
  ) {
    final joined = detectedHeaders.join(' ').toLowerCase();
    final base = joined.contains('phone')
        ? 'Phone_List'
        : 'Scan_${DateTime.now().month}_${DateTime.now().day}';
    final used = preview.sheetNames.map((s) => s.toLowerCase()).toSet();
    var candidate = base;
    var suffix = 2;
    while (used.contains(candidate.toLowerCase())) {
      candidate = '${base}_$suffix';
      suffix++;
    }
    return candidate;
  }

  bool _canAutoSaveTableGrid(DetectedTableGrid grid) {
    if (grid.cells.isEmpty || grid.colCount < 1) return false;
    var nonEmptyRows = 0;
    for (final row in grid.cells) {
      if (row.any((c) => c.trim().isNotEmpty)) nonEmptyRows++;
    }
    return nonEmptyRows > 0;
  }

  Uint8List _buildSampleBytes() {
    return ImageProcessingService.generateSampleDocumentImage(
      recordKey: 'INV-101',
      title: 'Office Supplies',
      valueText: '1250',
    );
  }

  OcrRecognitionResult _sampleOcrFallback() {
    return OcrRecognitionResult(
      rawText: 'ID: INV-101\nItem: Office Supplies\nAmount: 1250',
      filteredValue: '1250',
      detectedKey: 'INV-101',
      detectedLabel: 'Office Supplies',
      extractedLines: const [
        'ID: INV-101',
        'Item: Office Supplies',
        'Amount: 1250',
      ],
      extractedKeyValues: const {
        'ID': 'INV-101',
        'Item': 'Office Supplies',
        'Amount': '1250',
      },
      digitConfidences: ref
          .read(ocrServiceProvider)
          .scoreCharacterConfidences('1250', rawSource: '1250'),
      overallConfidence: 0.94,
    );
  }

  /// Overlaps native ML Kit word recognition and pixel divider extraction in
  /// parallel for sub-second table grid construction.
  Future<DetectedTableGrid?> _extractLocalTableFast(
    Uint8List imgBytes, {
    required OcrService ocrSvc,
    required TableDetectorService detector,
    bool preProcessed = false,
    String? sourceFilePath,
  }) async {
    try {
      final (elems, dividers) = await (
        ocrSvc.recognizeTableElementsFromBytes(
          imgBytes,
          isPreProcessed: preProcessed,
          sourceFilePath: sourceFilePath,
        ),
        detector.detectRawDividers(imgBytes),
      ).wait;
      if (elems.isEmpty) return null;
      return TableDetectorService.buildGridFromOcrElements(
        rowDividers: dividers.$1,
        colDividers: dividers.$2,
        hasDetectedRowLines: dividers.$3,
        hasDetectedColLines: dividers.$4,
        ocrElements: elems,
      );
    } catch (_) {
      return null;
    }
  }

  Future<DetectedTableGrid?> _extractGridForBatchPage(
    Uint8List rawBytes,
    ScanSession session,
  ) async {
    final settings = ref.read(appSettingsProvider);
    final ocrSvc = ref.read(ocrServiceProvider);
    final detector = ref.read(tableDetectorServiceProvider);
    final numbersOnly =
        _numbersOnlyMode || session.valueType == ColumnValueType.number;

    var grid = await _extractLocalTableFast(
      rawBytes,
      ocrSvc: ocrSvc,
      detector: detector,
    );
    if (grid != null &&
        TableDetectorService.isCoherentTableGrid(grid) &&
        !TableDetectorService.isLikelyGarbledOrSparseOcr(grid)) {
      grid = TableDetectorService.predictSemanticHeadersAndRelations(grid);
      return numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
    }

    if (settings.useAiVisionOcr) {
      final aiSvc = ref.read(aiVisionOcrServiceProvider);
      if (await aiSvc.hasConfiguredApiKey()) {
        try {
          final aiGrid = await aiSvc.extractStructuredTableWithAi(
            imageBytes: rawBytes,
            hintContext: ref.read(workspaceProvider).excelPreview?.headers.join(', '),
          );
          if (aiGrid.cells.any((r) => r.any((c) => c.trim().isNotEmpty))) {
            return numbersOnly
                ? TableDetectorService.toNumbersOnlyGrid(aiGrid)
                : aiGrid;
          }
        } catch (_) {}
      }
    }

    if (grid != null && TableDetectorService.isCoherentTableGrid(grid)) {
      grid = TableDetectorService.predictSemanticHeadersAndRelations(grid);
      return numbersOnly ? TableDetectorService.toNumbersOnlyGrid(grid) : grid;
    }

    final ocr = await ocrSvc.recognizeFromBytes(
      imageBytes: rawBytes,
      valueType: numbersOnly ? ColumnValueType.number : session.valueType,
      includeBarcode: false,
    );
    if (ocr.rawText.trim().isEmpty && ocr.extractedLines.isEmpty) return null;
    final fallback = numbersOnly
        ? TableDetectorService.buildNumbersGridFromText(ocr.rawText)
        : TableDetectorService.buildStructuredGridFromOcrResult(ocr);
    if (fallback.cells.isEmpty) return null;
    return TableDetectorService.predictSemanticHeadersAndRelations(fallback);
  }

  Future<void> _pickFromGallery() async {
    _isOverlayOpen = true;
    try {
      final picker = ImagePicker();
      final pickedList = await picker.pickMultiImage(
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 90,
      );
      if (pickedList.isEmpty) return;

      if (_autoBatchConfig != null) {
        for (var i = 0; i < pickedList.length; i++) {
          if (!mounted) break;
          setState(() {
            _batchProgressLabel =
                'Saving photo ${i + 1} of ${pickedList.length}...';
          });
          final bytes = await pickedList[i].readAsBytes();
          if (bytes.isEmpty) continue;
          await _captureAndProcess(
            overrideBytes: bytes,
            sourcePath: pickedList[i].path,
            fromAutoCapture: false,
            fromUploadedImage: true,
          );
        }
        if (mounted) {
          setState(() => _batchProgressLabel = null);
        }
        return;
      }

      if (pickedList.length == 1) {
        final bytes = await pickedList.first.readAsBytes();
        if (bytes.isEmpty) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Selected image file is empty.')),
            );
          }
          return;
        }
        await _captureAndProcess(
          overrideBytes: bytes,
          sourcePath: pickedList.first.path,
          fromAutoCapture: _autoCapture,
          fromUploadedImage: true,
        );
        return;
      }

      // Multi-photo batch without setup: read every page automatically and merge into one Excel preview.
      var ws = ref.read(workspaceProvider);
      if (ws.activeSession == null) {
        await ref.read(workspaceProvider.notifier).loadAll();
        ws = ref.read(workspaceProvider);
      }
      final session = ws.activeSession;
      if (session == null) return;

      setState(() => _isProcessing = true);
      final grids = <DetectedTableGrid>[];
      Uint8List? firstBytes;
      try {
        for (var i = 0; i < pickedList.length; i++) {
          if (!mounted) break;
          setState(() {
            _batchProgressLabel =
                'Reading page ${i + 1} of ${pickedList.length}...';
          });
          final bytes = await pickedList[i].readAsBytes();
          if (bytes.isEmpty) continue;
          firstBytes ??= bytes;
          final pageGrid = await _extractGridForBatchPage(bytes, session);
          if (pageGrid != null && pageGrid.cells.isNotEmpty) {
            grids.add(pageGrid);
          }
        }
      } finally {
        if (mounted) {
          setState(() {
            _isProcessing = false;
            _batchProgressLabel = null;
          });
        }
      }

      if (grids.isEmpty || !mounted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: AppTheme.warning,
              content: Text('Could not detect readable rows from selected images.'),
            ),
          );
        }
        return;
      }

      final combined = TableDetectorService.mergeMultiPageGrids(grids);
      await showScanToSheetPopup(
        context,
        tableGrid: combined,
        proofBytes: firstBytes,
        sourceImageBytes: firstBytes,
        initialNumbersOnly:
            _numbersOnlyMode || session.valueType == ColumnValueType.number,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.danger,
            content: Text('Could not open gallery image: $e'),
          ),
        );
      }
    } finally {
      _isOverlayOpen = false;
    }
  }

  Future<void> _launchMlKitDocumentScanner() async {
    _isOverlayOpen = true;
    try {
      final pages =
          await ref.read(ocrServiceProvider).scanWithDocumentScanner();
      if (pages.isNotEmpty) {
        final bytes = await File(pages.first).readAsBytes();
        await _captureAndProcess(
          overrideBytes: bytes,
          fromAutoCapture: _autoCapture,
          fromUploadedImage: true,
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Document Scanner requires Google Play Services; use Camera or Gallery.',
          ),
        ),
      );
    } finally {
      _isOverlayOpen = false;
    }
  }

  Future<void> _openBatchReviewSheet() async {
    if (_batchQueue.isEmpty) return;
    await showMobileBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => DraggableScrollableSheet(
          initialChildSize: 0.78,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          expand: false,
          builder: (_, scrollCtrl) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: [
                    const Icon(Icons.layers_rounded, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Batch Queue (${_batchQueue.length})',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() => _batchQueue.clear());
                        Navigator.pop(ctx);
                      },
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _batchQueue.length,
                  itemBuilder: (_, index) {
                    final item = _batchQueue[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SmartCard(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.rowKey,
                                    style: Theme.of(ctx).textTheme.titleMedium,
                                  ),
                                  if (item.rowLabel.isNotEmpty)
                                    Text(
                                      item.rowLabel,
                                      style: Theme.of(ctx).textTheme.bodySmall,
                                    ),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 96,
                              child: TextFormField(
                                initialValue: item.confirmedValue,
                                textAlign: TextAlign.center,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  labelText: 'Value',
                                ),
                                onChanged: (v) =>
                                    item.confirmedValue = v.trim(),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                color: AppTheme.danger,
                              ),
                              onPressed: () {
                                setState(() => _batchQueue.removeAt(index));
                                setModalState(() {});
                                if (_batchQueue.isEmpty && ctx.mounted) {
                                  Navigator.pop(ctx);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      final count = await _commitBatchQueue();
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: AppTheme.accent,
                            content: Text(
                              'Converted $count scanned items into sheet!',
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.done_all_rounded),
                    label: Text('Convert All ${_batchQueue.length} to Sheet'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<int> _commitBatchQueue() async {
    final notifier = ref.read(workspaceProvider.notifier);
    final items = List<_QueuedBatchScan>.from(_batchQueue);
    var saved = 0;
    for (final item in items) {
      await notifier.convertScanToSheet(
        rowKey: item.rowKey,
        rowLabel: item.rowLabel,
        rawOcrText: item.rawOcrText,
        confirmedValue: item.confirmedValue,
        digitConfidences: item.digitConfidences,
        overallConfidence: item.overallConfidence,
        croppedProofBytes: item.croppedProofBytes,
        barcodeValue: item.barcodeValue,
      );
      saved++;
    }
    if (mounted) {
      setState(() => _batchQueue.clear());
    }
    return saved;
  }

  Future<void> _openTemplateDesigner() async {
    final session = ref.read(workspaceProvider).activeSession;
    _isOverlayOpen = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TemplateDesignerScreen(
            initialColumn: session?.targetColumn ?? 'C',
          ),
        ),
      );
    } finally {
      _isOverlayOpen = false;
    }
  }

  bool _isStarterOnlyPreview(ExcelWorkbookPreview? preview) {
    if (preview == null) return true;
    if (preview.totalDataRows > 0) return false;
    final nonEmpty =
        preview.headers.map((h) => h.trim()).where((h) => h.isNotEmpty).toList();
    if (nonEmpty.isEmpty) return true;
    return ExcelService.isStarterHeaderRow(nonEmpty);
  }

  bool _isKeyFieldHeader(String header) {
    final l = header.toLowerCase().trim();
    return l == 'id' ||
        l.contains('reg') ||
        l.contains('roll') ||
        l.contains('usn') ||
        l.contains('htno') ||
        l.contains('hall') ||
        l.contains('seat') ||
        l.contains('code') ||
        l.contains('key');
  }

  _AutoBatchConfig _buildAutoBatchConfig({
    required List<String> headers,
    required bool matchByKey,
    required bool autoCameraOn,
    ExcelWorkbookPreview? preview,
  }) {
    final cleaned = [
      for (final h in headers)
        if (h.trim().isNotEmpty) h.trim(),
    ];
    final colMap = <String, String>{};
    final useExistingCols = preview != null && !_isStarterOnlyPreview(preview);

    if (useExistingCols) {
      final existing = preview.headers;
      final usedIndices = <int>{};
      var nextFreeCol = existing.length;

      bool headersRoughlyMatch(String a, String b) {
        final al = a.toLowerCase().trim();
        final bl = b.toLowerCase().trim();
        if (al.isEmpty || bl.isEmpty) return false;
        if (al == bl || al.contains(bl) || bl.contains(al)) return true;
        const groups = [
          ['reg', 'register', 'roll', 'usn', 'htno', 'id', 'key', 'code'],
          ['name', 'student', 'candidate'],
          ['mark', 'marks', 'score', 'total', 'amount', 'value'],
          ['subject', 'course', 'paper'],
          ['phone', 'mobile', 'contact'],
        ];
        for (final g in groups) {
          if (g.any((k) => al.contains(k)) && g.any((k) => bl.contains(k))) {
            return true;
          }
        }
        return false;
      }

      for (final h in cleaned) {
        var foundIdx = -1;
        for (var i = 0; i < existing.length; i++) {
          if (usedIndices.contains(i)) continue;
          if (existing[i].trim().toLowerCase() == h.toLowerCase()) {
            foundIdx = i;
            break;
          }
        }
        if (foundIdx == -1) {
          for (var i = 0; i < existing.length; i++) {
            if (usedIndices.contains(i)) continue;
            if (headersRoughlyMatch(h, existing[i])) {
              foundIdx = i;
              break;
            }
          }
        }
        if (foundIdx >= 0) {
          usedIndices.add(foundIdx);
          colMap[h] = ExcelService.indexToColumnLetter(foundIdx);
        } else {
          while (usedIndices.contains(nextFreeCol)) {
            nextFreeCol++;
          }
          usedIndices.add(nextFreeCol);
          colMap[h] = ExcelService.indexToColumnLetter(nextFreeCol);
          nextFreeCol++;
        }
      }
    } else {
      for (var i = 0; i < cleaned.length; i++) {
        colMap[cleaned[i]] = ExcelService.indexToColumnLetter(i);
      }
    }

    final keyHeader = cleaned.firstWhere(
      _isKeyFieldHeader,
      orElse: () => cleaned.isNotEmpty ? cleaned.first : '',
    );

    return _AutoBatchConfig(
      headers: cleaned,
      columnLettersByHeader: colMap,
      keyHeader: keyHeader,
      matchByKey: matchByKey,
      autoCameraOn: autoCameraOn,
    );
  }

  Future<void> _showAutoBatchSetupSheet() async {
    _isOverlayOpen = true;
    final l10n = AppLocalizations.of(context);
    final ws = ref.read(workspaceProvider);
    final preview = ws.excelPreview;
    final hasCustomSheetHeaders =
        preview != null && !_isStarterOnlyPreview(preview);
    final existingHeaders = hasCustomSheetHeaders
        ? preview.headers.where((h) => h.trim().isNotEmpty).toList()
        : const <String>[];
    final initialCols = _autoBatchConfig?.headers.join(', ') ??
        (existingHeaders.isNotEmpty
            ? existingHeaders.join(', ')
            : 'Reg No, Mark');
    final colsCtrl = TextEditingController(text: initialCols);
    var matchByKey = _autoBatchConfig?.matchByKey ?? true;
    var autoCameraOn = _autoBatchConfig?.autoCameraOn ?? true;

    List<String> parseFields(String raw) => raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    void toggleFieldChip(
      String field,
      void Function(void Function()) setSheetState,
    ) {
      final current = parseFields(colsCtrl.text);
      final idx = current.indexWhere(
        (f) => f.toLowerCase() == field.toLowerCase(),
      );
      if (idx >= 0) {
        if (current.length > 1) {
          current.removeAt(idx);
        }
      } else {
        current.add(field);
      }
      setSheetState(() {
        colsCtrl.text = current.join(', ');
      });
    }

    try {
      await showMobileBottomSheet<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setSheetState) {
            final currentPreview = ref.read(workspaceProvider).excelPreview;
            final selectedFields = parseFields(colsCtrl.text);
            final selectedLower =
                selectedFields.map((e) => e.toLowerCase()).toSet();
            final presets = <({String label, String cols})>[
              (label: 'Marks (Reg + Mark)', cols: 'Reg No, Mark'),
              (label: 'Full Marks (Reg + Name + Mark)', cols: 'Reg No, Name, Mark'),
              (label: 'Subject (Reg + Subject + Mark)', cols: 'Reg No, Subject, Mark'),
              (label: 'Phone Book (Name + Phone)', cols: 'Name, Phone Number'),
              (label: 'Bills (Item + Amount)', cols: 'Item, Amount'),
            ];
            const quickFieldTags = [
              'Reg No',
              'Name',
              'Mark',
              'Subject',
              'Q1',
              'Q2',
              'Total',
              'Section',
              'Grade',
            ];

            return SingleChildScrollView(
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
                      const Icon(
                        Icons.checklist_rtl_rounded,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.t('auto_booklet_title'),
                          style: Theme.of(ctx).textTheme.titleLarge,
                        ),
                      ),
                      if (_autoBatchConfig != null)
                        TextButton(
                          onPressed: () {
                            _autoCaptureTimer?.cancel();
                            setState(() {
                              _autoBatchConfig = null;
                              _autoCapture = false;
                              _autoStatusMessage = null;
                              _lastAutoSavedSignature = null;
                            });
                            Navigator.pop(ctx);
                          },
                          child: const Text('Turn Off'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.t('auto_booklet_desc'),
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  if (currentPreview != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.accent.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.table_chart_outlined,
                            size: 18,
                            color: AppTheme.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Excel: ${ExcelService.cleanDisplayTitle(currentPreview.fileName)} (${currentPreview.activeSheet})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(ctx)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _openQuickSheetPicker();
                            },
                            child: const Text('Switch'),
                          ),
                        ],
                      ),
                    ),
                  if (existingHeaders.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Columns in Your Excel (Tap to pick)',
                      style: Theme.of(ctx).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: existingHeaders.map((h) {
                        final isSelected =
                            selectedLower.contains(h.toLowerCase());
                        return FilterChip(
                          selected: isSelected,
                          label: Text(h),
                          onSelected: (_) => toggleFieldChip(h, setSheetState),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Quick Presets',
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: presets
                        .map(
                          (p) => ActionChip(
                            label: Text(p.label),
                            onPressed: () =>
                                setSheetState(() => colsCtrl.text = p.cols),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: colsCtrl,
                    onChanged: (_) => setSheetState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Required Fields (comma separated)',
                      hintText: 'e.g. Reg No, Mark',
                      prefixIcon: Icon(Icons.view_column_rounded),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: quickFieldTags.map((tag) {
                      final isSelected =
                          selectedLower.contains(tag.toLowerCase());
                      return FilterChip(
                        selected: isSelected,
                        visualDensity: VisualDensity.compact,
                        label: Text(tag),
                        onSelected: (_) => toggleFieldChip(tag, setSheetState),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(
                      Icons.videocam_outlined,
                      color: AppTheme.accent,
                    ),
                    title: Text(l10n.t('auto_camera_on')),
                    subtitle: Text(l10n.t('auto_camera_on_sub')),
                    value: autoCameraOn,
                    onChanged: (v) => setSheetState(() => autoCameraOn = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.merge_type_rounded),
                    title: const Text('Update row if Reg No / ID matches'),
                    subtitle: const Text(
                      'Matches existing student row & avoids duplicates',
                    ),
                    value: matchByKey,
                    onChanged: (v) => setSheetState(() => matchByKey = v),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Flexible(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final created = await showCreateNewSheetBottomSheet(
                              context,
                              ref,
                            );
                            if (created != null && ctx.mounted) {
                              setSheetState(() {});
                            }
                          },
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('New Excel', maxLines: 1),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.accent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: selectedFields.isEmpty
                              ? null
                              : () async {
                                  final latestPreview =
                                      ref.read(workspaceProvider).excelPreview;
                                  final nextConfig = _buildAutoBatchConfig(
                                    headers: selectedFields,
                                    matchByKey: matchByKey,
                                    autoCameraOn: autoCameraOn,
                                    preview: latestPreview,
                                  );
                                  final curSession =
                                      ref.read(workspaceProvider).activeSession;
                                  if (curSession != null &&
                                      curSession.mode == ScanMode.table) {
                                    await ref
                                        .read(workspaceProvider.notifier)
                                        .updateActiveMode(ScanMode.document);
                                  }
                                  if (!mounted) return;
                                  setState(() {
                                    _autoBatchConfig = nextConfig;
                                    _rapidBatchMode = false;
                                    _lastAutoSavedSignature = null;
                                    _lastAutoTableSignature = null;
                                    _autoCapture = autoCameraOn;
                                    _autoStatusIsSuccess = false;
                                    _autoStatusMessage = autoCameraOn
                                        ? 'Auto Booklet ON (${nextConfig.headers.join(', ')}) • Hold Booklet #1'
                                        : 'Fields set: ${nextConfig.headers.join(', ')} • Tap Scan';
                                  });
                                  if (autoCameraOn) {
                                    _startAutoCaptureTimer();
                                  } else {
                                    _autoCaptureTimer?.cancel();
                                  }
                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                  }
                                },
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${l10n.t('start_auto_scan')} (${selectedFields.length})',
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_autoBatchConfig != null && currentPreview != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          showExcelWorkbookPreviewSheet(
                            context,
                            currentPreview,
                          );
                        },
                        icon: const Icon(Icons.table_view_rounded, size: 18),
                        label: const Text('View Saved Excel'),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      );
    } finally {
      colsCtrl.dispose();
      _isOverlayOpen = false;
    }
  }

  Future<void> _openQuickSheetPicker() async {
    _isOverlayOpen = true;
    try {
      await showMobileBottomSheet<void>(
        context: context,
        builder: (ctx) {
          final ws = ref.read(workspaceProvider);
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
                Text(
                  'Target Excel File',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                SavedSheetsQuickPickerList(
                  sessions: ws.sessions,
                  activeSessionId: ws.activeSession?.id,
                  onSelect: (s) async {
                    Navigator.pop(ctx);
                    await ref.read(workspaceProvider.notifier).selectSession(s);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.upload_file_rounded,
                    color: AppTheme.primary,
                  ),
                  title: const Text('Upload File (Excel, PDF, PPT, TXT, Image)'),
                  subtitle: const Text(
                    'Pick 1 or many .xlsx / .csv files or scan a document',
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await pickAndUploadExcelWorkbook(
                      context,
                      ref,
                      activateOnCurrentSession: true,
                      openEditorOnSuccess: false,
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.add_rounded, color: AppTheme.accent),
                  title: const Text('Create New Excel'),
                  subtitle: const Text('Start fresh or pick a ready template'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await showCreateNewSheetBottomSheet(context, ref);
                  },
                ),
                if (ws.excelPreview != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.visibility_outlined),
                    title: const Text('View Current Sheet'),
                    subtitle: Text(
                      ExcelService.cleanDisplayTitle(
                        ws.excelPreview!.fileName,
                      ),
                    ),
                    onTap: () async {
                      final preview = ref.read(workspaceProvider).excelPreview;
                      Navigator.pop(ctx);
                      if (preview != null && mounted) {
                        await showExcelWorkbookPreviewSheet(context, preview);
                      }
                    },
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.tune_rounded),
                  title: const Text('Advanced Sheet Setup'),
                  subtitle: const Text('Target column, value type & templates'),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SetupScreen()),
                    );
                  },
                ),
              ],
            ),
          );
        },
      );
    } finally {
      _isOverlayOpen = false;
    }
  }

  Future<void> _openScannerToolsSheet() async {
    final l10n = AppLocalizations.of(context);
    final excelSvc = ref.read(excelServiceProvider);
    _isOverlayOpen = true;
    try {
      await showMobileBottomSheet<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setSheetState) => ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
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
                  Text(
                    l10n.t('scanner_options'),
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  SmartCard(
                    color: _autoBatchConfig != null
                        ? AppTheme.accent.withValues(alpha: 0.10)
                        : null,
                    borderColor: _autoBatchConfig != null
                        ? AppTheme.accent.withValues(alpha: 0.45)
                        : null,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showAutoBatchSetupSheet();
                    },
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppTheme.accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.bolt_rounded,
                            color: AppTheme.accent,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _autoBatchConfig != null
                                    ? 'Batch Auto-Save Active'
                                    : 'Batch Auto-Save (Set Columns Once)',
                                style: Theme.of(ctx)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                _autoBatchConfig != null
                                    ? 'Saving ${_autoBatchConfig!.headers.join(', ')} (${_autoBatchConfig!.savedCount} saved)'
                                    : 'Save multiple marks/rows straight to Excel without popups',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppTheme.s16),
                  Text(
                    'Capture Preferences',
                    style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Theme.of(ctx)
                              .colorScheme
                              .onSurface
                              .withValues(alpha: 0.62),
                        ),
                  ),
                  const SizedBox(height: 4),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.flash_auto_rounded),
                    title: const Text('Instant Auto-Save'),
                    subtitle: const Text(
                      'Skip review popup and write straight to Excel',
                    ),
                    value: ref.read(appSettingsProvider).skipPopupQuickConvert,
                    onChanged: (v) {
                      ref
                          .read(appSettingsProvider.notifier)
                          .setSkipPopupQuickConvert(v);
                      setSheetState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.pin_outlined),
                    title: const Text('Numbers Only Scan'),
                    subtitle: const Text(
                      'Keep digits only; skip extra symbols & labels',
                    ),
                    value: _numbersOnlyMode,
                    onChanged: (v) {
                      setState(() => _numbersOnlyMode = v);
                      setSheetState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.layers_outlined),
                    title: const Text('Batch Queue Mode'),
                    subtitle: const Text('Review multiple scans before saving'),
                    value: _rapidBatchMode,
                    onChanged: (v) {
                      setState(() {
                        _rapidBatchMode = v;
                        if (_rapidBatchMode && _autoCapture) {
                          _autoCapture = false;
                          _autoCaptureTimer?.cancel();
                          _autoStatusMessage = null;
                        }
                      });
                      setSheetState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.brightness_6_outlined),
                    title: Text(l10n.t('dark_hall')),
                    subtitle: const Text('Boost frame brightness in dim light'),
                    value: _darkHallMode,
                    onChanged: (v) {
                      setState(() => _darkHallMode = v);
                      setSheetState(() {});
                    },
                  ),
                  const Divider(height: 16),
                  Text(
                    'More Tools',
                    style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Theme.of(ctx)
                              .colorScheme
                              .onSurface
                              .withValues(alpha: 0.62),
                        ),
                  ),
                  const SizedBox(height: 4),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.mic_rounded,
                      color: AppTheme.accent,
                    ),
                    title: const Text('Voice-to-Row Entry'),
                    subtitle: const Text(
                      'Speak values directly into active Excel',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      final activePreview =
                          ref.read(workspaceProvider).excelPreview;
                      Navigator.pop(ctx);
                      if (!mounted) return;
                      if (activePreview != null) {
                        showVoiceToRowSheet(context, ref, activePreview);
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Open or create an Excel sheet first for voice entry.',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.document_scanner_outlined),
                    title: const Text('Document Edge Scanner'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      _launchMlKitDocumentScanner();
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.crop_free_rounded),
                    title: const Text('Scan Area Designer'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      _openTemplateDesigner();
                    },
                  ),
                  if (_cameraReady && _maxZoom >= 1.4)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.zoom_in_rounded),
                      title: const Text('Camera Zoom'),
                      trailing: Text(
                        '${_zoomLevel.toStringAsFixed(1)}x',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      onTap: () async {
                        await _cycleZoom();
                        setSheetState(() {});
                      },
                    ),
                  if (excelSvc.canUndo)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.undo_rounded),
                      title: const Text('Undo Last Sheet Save'),
                      onTap: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        Navigator.pop(ctx);
                        await excelSvc.undoLastWrite();
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(content: Text('Undid last write')),
                          );
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      _isOverlayOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ws = ref.watch(workspaceProvider);
    final settings = ref.watch(appSettingsProvider);

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            // 1. Live Camera Preview
            Positioned.fill(
              child: _permissionStatus != AppPermissionStatus.granted
                  ? ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: EmptyStateView(
                        icon: Icons.no_photography_rounded,
                        title: 'Camera Permission Needed',
                        subtitle:
                            'Allow camera access to scan documents, or pick from Gallery.',
                        actionLabel:
                            _permissionStatus == AppPermissionStatus.permanentlyDenied
                                ? 'Open App Settings'
                                : 'Grant Camera Access',
                        onAction: () {
                          if (_permissionStatus ==
                              AppPermissionStatus.permanentlyDenied) {
                            ref.read(permissionServiceProvider).openSystemSettings();
                          } else {
                            _initCamera();
                          }
                        },
                      ),
                    )
                  : _cameraReady && _cameraController != null
                      ? RepaintBoundary(
                          child: _NativeCameraViewport(
                            controller: _cameraController!,
                          ),
                        )
                      : _cameraInitializing
                          ? const ColoredBox(
                              color: Color(0xFF0F172A),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircularProgressIndicator(
                                      color: AppTheme.accent,
                                    ),
                                    SizedBox(height: 12),
                                    Text(
                                      'Starting Camera...',
                                      style: TextStyle(color: Colors.white70),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : _OfflinePreviewBackdrop(
                              darkHallMode: _darkHallMode,
                              onPickGallery:
                                  _isProcessing ? null : _pickFromGallery,
                              onSetupFields:
                                  _isProcessing ? null : _showAutoBatchSetupSheet,
                              activeFieldsLabel: _autoBatchConfig != null
                                  ? '${_autoBatchConfig!.headers.join(', ')} (${_autoBatchConfig!.savedCount} saved)'
                                  : null,
                            ),
            ),

            // 2. Tap-to-Focus + Single Clean Adjustable Scan Frame
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth;
                  final h = box.maxHeight;
                  final rect = ws.selectedArea;
                  final left = rect.left * w;
                  final top = rect.top * h;
                  final width = rect.width * w;
                  final height = rect.height * h;

                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapDown: (d) => _onTapToFocus(d, box),
                    child: Stack(
                      children: [
                        if (_focusPointNormalized != null)
                          Positioned(
                            left: (_focusPointNormalized!.dx * w - 28)
                                .clamp(8.0, w - 64),
                            top: (_focusPointNormalized!.dy * h - 28)
                                .clamp(8.0, h - 64),
                            child: IgnorePointer(
                              child: Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.amberAccent,
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (_cameraReady &&
                            ws.activeSession?.mode == ScanMode.singleValue)
                          Positioned(
                            left: left,
                            top: top,
                            width: width,
                            height: height,
                            child: GestureDetector(
                              onPanUpdate: (details) {
                                final nextLeft = ((left + details.delta.dx) / w)
                                    .clamp(0.05, 0.90 - rect.width);
                                final nextTop = ((top + details.delta.dy) / h)
                                    .clamp(0.12, 0.80 - rect.height);
                                ref.read(workspaceProvider.notifier).setSelectedArea(
                                      rect.copyWith(left: nextLeft, top: nextTop),
                                    );
                              },
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppTheme.accent.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppTheme.accent,
                                    width: 2.2,
                                  ),
                                ),
                                child: Stack(
                                  children: [
                                    Positioned(
                                      right: 0,
                                      bottom: 0,
                                      child: GestureDetector(
                                        onPanUpdate: (d) {
                                          final nextW = ((width + d.delta.dx) / w)
                                              .clamp(0.24, 0.90);
                                          final nextH = ((height + d.delta.dy) / h)
                                              .clamp(0.12, 0.70);
                                          ref
                                              .read(workspaceProvider.notifier)
                                              .setSelectedArea(
                                                rect.copyWith(
                                                  width: nextW,
                                                  height: nextH,
                                                ),
                                              );
                                        },
                                        child: Container(
                                          width: 26,
                                          height: 26,
                                          decoration: const BoxDecoration(
                                            color: AppTheme.accent,
                                            borderRadius: BorderRadius.only(
                                              topLeft: Radius.circular(8),
                                              bottomRight: Radius.circular(12),
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.open_in_full_rounded,
                                            size: 14,
                                            color: Colors.white,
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
                    ),
                  );
                },
              ),
            ),

            // 3. Clean Minimal Camera Top Bar (Sheet badge, Auto pill, Flash, Options)
            Positioned(
              left: 12,
              right: 12,
              top: 10,
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: _openQuickSheetPicker,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.table_chart_outlined,
                                size: 15,
                                color: AppTheme.accent,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  ws.excelPreview != null
                                      ? ExcelService.cleanDisplayTitle(
                                          ws.excelPreview!.fileName,
                                        )
                                      : 'Pick Sheet',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 16,
                                color: Colors.white70,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 3,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message:
                                  'Quick Scan (1-tap direct save without popup)',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  final next = !settings.skipPopupQuickConvert;
                                  ref
                                      .read(appSettingsProvider.notifier)
                                      .setSkipPopupQuickConvert(next);
                                  setState(() {
                                    _autoStatusIsSuccess = next;
                                    _autoStatusMessage = next
                                        ? 'Quick Save ON • Scans save straight to Excel'
                                        : null;
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: settings.skipPopupQuickConvert
                                        ? AppTheme.warning
                                        : Colors.black.withValues(alpha: 0.58),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.bolt_rounded,
                                        size: 15,
                                        color: Colors.white,
                                      ),
                                      SizedBox(width: 3),
                                      Text(
                                        'Quick',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: _toggleAutoCapture,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: _autoCapture
                                      ? AppTheme.accent
                                      : Colors.black.withValues(alpha: 0.58),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _autoCapture
                                          ? Icons.timer_rounded
                                          : Icons.timer_off_outlined,
                                      size: 15,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      l10n.t('auto_capture'),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton.filledTonal(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 36,
                                height: 36,
                              ),
                              style: IconButton.styleFrom(
                                backgroundColor:
                                    Colors.black.withValues(alpha: 0.58),
                                foregroundColor:
                                    _flashOn ? Colors.amber : Colors.white,
                              ),
                              tooltip: l10n.t('flash'),
                              onPressed: _toggleFlash,
                              icon: Icon(
                                _flashOn
                                    ? Icons.flash_on_rounded
                                    : Icons.flash_off_rounded,
                                size: 19,
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton.filledTonal(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 36,
                                height: 36,
                              ),
                              style: IconButton.styleFrom(
                                backgroundColor:
                                    Colors.black.withValues(alpha: 0.58),
                                foregroundColor: Colors.white,
                              ),
                              tooltip: 'Scanner Options',
                              onPressed: _openScannerToolsSheet,
                              icon:
                                  const Icon(Icons.more_horiz_rounded, size: 19),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            if (_autoBatchConfig != null || _batchProgressLabel != null)
              Positioned(
                left: 14,
                right: 14,
                top: 62,
                child: Center(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: _showAutoBatchSetupSheet,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: (_autoStatusIsSuccess
                                ? AppTheme.accent
                                : Colors.black87)
                            .withValues(alpha: 0.90),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _autoStatusIsSuccess
                              ? Colors.white70
                              : AppTheme.accent,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _autoStatusIsSuccess
                                ? Icons.check_circle_rounded
                                : Icons.checklist_rtl_rounded,
                            size: 15,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _batchProgressLabel ??
                                  _autoStatusMessage ??
                                  'Auto Booklet: ${_autoBatchConfig!.headers.join(', ')} (${_autoBatchConfig!.savedCount} saved)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.tune_rounded,
                            size: 14,
                            color: Colors.white70,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            else if (_autoCapture || _autoStatusMessage != null)
              Positioned(
                left: 14,
                right: 14,
                top: 62,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: (_autoStatusIsSuccess
                              ? AppTheme.accent
                              : Colors.black87)
                          .withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _autoStatusIsSuccess
                            ? Colors.white70
                            : AppTheme.accent.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _autoStatusIsSuccess
                              ? Icons.check_circle_rounded
                              : Icons.auto_awesome_motion_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _autoStatusMessage ??
                                'Auto Convert (${ws.excelPreview?.fileName ?? 'Sheet'})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              Positioned(
                left: 14,
                right: 14,
                top: 62,
                child: Center(
                  child: InkWell(
                    key: const Key('auto_fields_setup_pill'),
                    borderRadius: BorderRadius.circular(16),
                    onTap: _showAutoBatchSetupSheet,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppTheme.accent.withValues(alpha: 0.55),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.checklist_rtl_rounded,
                            size: 14,
                            color: AppTheme.accent,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              l10n.t('set_fields_banner'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            if (_autoBatchConfig != null &&
                _autoBatchConfig!.savedCount > 0 &&
                !_isProcessing &&
                _batchQueue.isEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: 148,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.80),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.check_circle_rounded,
                          size: 15,
                          color: AppTheme.accent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '#${_autoBatchConfig!.savedCount}: ${_autoBatchConfig!.lastSavedSummary ?? 'Saved'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_autoBatchConfig!.lastSavedResult != null) ...[
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: () async {
                              final res = _autoBatchConfig!.lastSavedResult!;
                              await ref
                                  .read(workspaceProvider.notifier)
                                  .deleteResultAndUndo(res);
                              _lastAutoSavedSignature = null;
                              if (mounted && _autoBatchConfig != null) {
                                setState(() {
                                  final c = _autoBatchConfig!.savedCount;
                                  _autoBatchConfig = _autoBatchConfig!.copyWith(
                                    savedCount: c > 0 ? c - 1 : 0,
                                    clearLastSaved: true,
                                  );
                                  _autoStatusIsSuccess = false;
                                  _autoStatusMessage =
                                      'Undid last scan — rescan booklet';
                                });
                              }
                            },
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Text(
                                'Undo',
                                style: TextStyle(
                                  color: Colors.amberAccent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (ws.excelPreview != null) ...[
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () async {
                              _isOverlayOpen = true;
                              try {
                                await showExcelWorkbookPreviewSheet(
                                  context,
                                  ws.excelPreview!,
                                );
                              } finally {
                                _isOverlayOpen = false;
                              }
                            },
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Text(
                                'View Excel',
                                style: TextStyle(
                                  color: AppTheme.accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

            if (_batchQueue.isNotEmpty)
              Positioned(
                right: 14,
                bottom: 148,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.accent,
                  ),
                  onPressed: _openBatchReviewSheet,
                  icon: const Icon(Icons.playlist_add_check_rounded),
                  label: Text('Save Batch (${_batchQueue.length})'),
                ),
              ),

            if (_isProcessing)
              Positioned(
                left: 24,
                right: 24,
                bottom: 148,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _batchProgressLabel ?? 'Reading & saving...',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Clean 1-Tap Scan Mode Bar right above camera dock
            Positioned(
              left: 16,
              right: 16,
              bottom: 102,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final opt in const [
                          (
                            mode: ScanMode.table,
                            label: 'Table',
                            icon: Icons.grid_on_rounded,
                          ),
                          (
                            mode: ScanMode.document,
                            label: 'Form / Text',
                            icon: Icons.article_outlined,
                          ),
                          (
                            mode: ScanMode.singleValue,
                            label: 'Single Cell',
                            icon: Icons.pin_rounded,
                          ),
                        ])
                          GestureDetector(
                            onTap: _isProcessing
                                ? null
                                : () {
                                    HapticFeedback.selectionClick();
                                    ref
                                        .read(workspaceProvider.notifier)
                                        .updateActiveMode(opt.mode);
                                  },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: (ws.activeSession?.mode ?? ScanMode.table) ==
                                        opt.mode
                                    ? AppTheme.accent
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    opt.icon,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    opt.label,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight:
                                          (ws.activeSession?.mode ?? ScanMode.table) ==
                                                  opt.mode
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // 4. Clean 3-Button Camera Dock (Gallery • Scan • Test Sample)
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _DockActionTile(
                        icon: Icons.photo_library_outlined,
                        label: 'Gallery',
                        onTap: _isProcessing ? null : _pickFromGallery,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: GestureDetector(
                        onTap: _isProcessing ? null : () => _captureAndProcess(),
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color:
                                _isProcessing ? Colors.grey : AppTheme.accent,
                            border: Border.all(color: Colors.white, width: 3.5),
                          ),
                          child: _isProcessing
                              ? const Padding(
                                  padding: EdgeInsets.all(18),
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 3,
                                  ),
                                )
                              : const Icon(
                                  Icons.camera_alt_rounded,
                                  color: Colors.white,
                                  size: 26,
                                ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: _DockActionTile(
                        icon: Icons.science_outlined,
                        label: l10n.t('demo_sample'),
                        color: Colors.white70,
                        onTap: _isProcessing
                            ? null
                            : () => _captureAndProcess(
                                  overrideBytes: _buildSampleBytes(),
                                  isSample: true,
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
    );
  }
}

class _NativeCameraViewport extends StatelessWidget {
  final CameraController controller;

  const _NativeCameraViewport({required this.controller});

  @override
  Widget build(BuildContext context) {
    final previewSize = controller.value.previewSize;
    if (previewSize == null) {
      return CameraPreview(controller);
    }
    final isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;
    final boxWidth = isPortrait ? previewSize.height : previewSize.width;
    final boxHeight = isPortrait ? previewSize.width : previewSize.height;

    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: boxWidth,
          height: boxHeight,
          child: CameraPreview(controller),
        ),
      ),
    );
  }
}

class _DockActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _DockActionTile({
    required this.icon,
    required this.label,
    this.color = Colors.white,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: onTap == null ? Colors.white38 : color, size: 22),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: onTap == null ? Colors.white38 : color,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflinePreviewBackdrop extends StatelessWidget {
  final bool darkHallMode;
  final VoidCallback? onPickGallery;
  final VoidCallback? onSetupFields;
  final String? activeFieldsLabel;

  const _OfflinePreviewBackdrop({
    required this.darkHallMode,
    this.onPickGallery,
    this.onSetupFields,
    this.activeFieldsLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: darkHallMode
              ? const [Color(0xFF0B1120), Color(0xFF1E293B)]
              : const [Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Center(
        child: Builder(
          builder: (cardCtx) {
            final cardScheme = Theme.of(cardCtx).colorScheme;
            final cardDark =
                Theme.of(cardCtx).brightness == Brightness.dark;
            return Container(
              width: 268,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
              decoration: BoxDecoration(
                color: cardDark
                    ? cardScheme.surface.withValues(alpha: 0.94)
                    : Colors.white.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(24),
                border: cardDark
                    ? Border.all(
                        color: cardScheme.outlineVariant.withValues(alpha: 0.7),
                      )
                    : null,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.document_scanner_rounded,
                      color: AppTheme.accent,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Ready to Scan',
                    style: TextStyle(
                      color: cardScheme.onSurface,
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Point camera at your sheet or pick a photo directly.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: cardScheme.onSurfaceVariant,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
              if (onPickGallery != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.accent,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 42),
                    ),
                    onPressed: onPickGallery,
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Choose Photo'),
                  ),
                ),
              ],
              if (onSetupFields != null) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: onSetupFields,
                    icon: const Icon(Icons.checklist_rtl_rounded, size: 18),
                    label: Text(
                      activeFieldsLabel != null
                          ? activeFieldsLabel!
                          : 'Set Required Fields',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    ),
  ),
    );
  }
}
