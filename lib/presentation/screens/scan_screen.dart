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
import '../../data/services/image_processing_service.dart';
import '../../data/services/ocr_service.dart';
import '../../data/services/permission_service.dart';
import '../../data/services/table_detector_service.dart';
import '../../domain/entities/academic.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import 'omr_grader_sheet.dart';
import 'result_bottom_sheet.dart';
import 'table_editor_screen.dart';
import 'template_designer_screen.dart';

class _QueuedBatchScan {
  String registerNumber;
  final String rawOcrText;
  String confirmedValue;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;
  final Uint8List croppedProofBytes;
  final String? bookletBarcode;
  final List<double> questionWiseMarks;
  final bool isDuplicate;

  _QueuedBatchScan({
    required this.registerNumber,
    required this.rawOcrText,
    required this.confirmedValue,
    required this.digitConfidences,
    required this.overallConfidence,
    required this.croppedProofBytes,
    this.bookletBarcode,
    this.questionWiseMarks = const [],
    this.isDuplicate = false,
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
  final List<_QueuedBatchScan> _batchQueue = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final settings = ref.read(appSettingsProvider);
    _darkHallMode = settings.darkHallDefault;
    _autoCapture = settings.autoCaptureDefault;
    if (_autoCapture) {
      _autoStatusMessage = 'Auto Excel ON • Align booklet inside box';
      _startAutoCaptureTimer();
    }
    _initCamera();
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
      if (_cameraController == null && !_isProcessing) {
        _initCamera();
      }
      if (_autoCapture) {
        _startAutoCaptureTimer();
      }
    }
  }

  Future<void> _initCamera() async {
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
      // Emulator or headless environment without physical camera: Sample & Gallery still work.
      if (mounted) {
        setState(() {
          _cameraReady = false;
          _cameraInitializing = false;
        });
      }
    }
  }

  Future<void> _toggleFlash() async {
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
    // Auto-capture directly to Excel once framing stabilizes when camera is active
    _autoCaptureTimer = Timer.periodic(const Duration(seconds: 3), (_) {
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
        _autoStatusMessage = 'Auto Excel ON (Col $col) • Point at booklet';
      } else {
        _autoStatusMessage = null;
        _autoStatusIsSuccess = false;
      }
    });
    if (next) {
      _startAutoCaptureTimer();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          backgroundColor: AppTheme.accent,
          content: Text(
            'Auto Capture to Excel ON — verified marks save automatically to Col $col.',
          ),
        ),
      );
    } else {
      _autoCaptureTimer?.cancel();
    }
  }

  Future<void> _captureAndProcess({
    Uint8List? overrideBytes,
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
            content: Text('Please select or set up an Excel sheet first.'),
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
    final autoSaveMode = fromAutoCapture || (_autoCapture && isSample);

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
      if (overrideBytes != null) {
        rawBytes = overrideBytes;
      } else if (_cameraReady && _cameraController != null) {
        final shot = await _cameraController!.takePicture();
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

      final settings = ref.read(appSettingsProvider);
      final processed =
          await ref.read(imageProcessingServiceProvider).processForOcr(
                sourceBytes: rawBytes,
                selectedArea: ws.selectedArea,
                autoFixLowLight: settings.autoFixLowLight,
                autoSharpen: true,
                autoDeskew: true,
              );

      if (mode == ScanMode.table) {
        DetectedTableGrid finalGrid;
        if (isSample) {
          finalGrid = TableDetectorService.defaultSampleGrid();
        } else {
          List<OcrPositionedElement> tableElements = const [];
          try {
            tableElements = await ref
                .read(ocrServiceProvider)
                .recognizeTableElementsFromBytes(processed.enhancedBytes);
          } catch (_) {
            tableElements = const [];
          }
          finalGrid = await ref
              .read(tableDetectorServiceProvider)
              .detectTableGridWithOcr(
                processed.enhancedBytes,
                ocrElements: tableElements,
              );
        }

        final roles = TableDetectorService.guessTableColumnRoles(finalGrid);
        if (autoSaveMode && _canAutoSaveTableGrid(finalGrid, roles.regCol, roles.markCol)) {
          final tableSig = finalGrid.cells.map((r) => r.join('|')).join('\n');
          if (tableSig == _lastAutoTableSignature) {
            if (mounted) {
              setState(() {
                _autoStatusIsSuccess = false;
                _autoStatusMessage =
                    'Table already saved — align next sheet';
              });
            }
            return;
          }
          final targetCol = session.targetColumn;
          final mapping = <int, ColumnRule>{
            roles.regCol: ColumnRule(
              excelColumnLetter:
                  ws.excelPreview?.registerColumnLetter ?? 'A',
              headerName: 'Register No',
              valueType: ColumnValueType.registerNo,
            ),
            if (roles.nameCol != null)
              roles.nameCol!: ColumnRule(
                excelColumnLetter:
                    ws.excelPreview?.studentNameColumnLetter ?? 'B',
                headerName: 'Student Name',
                valueType: ColumnValueType.text,
              ),
            roles.markCol: ColumnRule(
              excelColumnLetter: targetCol,
              headerName: 'Mark',
              valueType: session.valueType,
              minNumeric: 0,
              maxNumeric: 100,
            ),
          };
          final written = await ref
              .read(workspaceProvider.notifier)
              .saveTableGridToExcel(
                grid: finalGrid,
                columnMapping: mapping,
                registerColIndex: roles.regCol,
              );
          _lastAutoTableSignature = tableSig;
          HapticFeedback.heavyImpact();
          if (mounted) {
            setState(() {
              _autoStatusIsSuccess = true;
              _autoStatusMessage =
                  'Auto-saved $written table rows to Excel (Col $targetCol) ✓';
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                backgroundColor: AppTheme.accent,
                content: Text(
                  'Auto-saved $written table rows directly to Excel!',
                ),
              ),
            );
          }
          return;
        }

        if (!mounted) return;
        setState(() => _isProcessing = false);
        _isOverlayOpen = true;
        try {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TableEditorScreen(initialGrid: finalGrid),
            ),
          );
        } finally {
          _isOverlayOpen = false;
        }
        return;
      }

      // Run on-device ML Kit OCR + handwriting correction map + Excel register match
      final corrections = await ref
          .read(storageRepositoryProvider)
          .getHandwritingCorrections(user?.id ?? 'USR-STAFF-01');
      final knownRegs = <String>{
        ...?ws.excelPreview?.registerToRowIndex.keys,
        ...ws.students.map((s) => s.registerNumber),
      };

      // For uploaded images (Gallery / Doc Scan), scan the full enhanced image so marks
      // and register numbers anywhere on the sheet are extracted accurately.
      final primaryOcrBytes =
          fromUploadedImage ? processed.enhancedBytes : processed.croppedRegionBytes;
      final proofBytes =
          fromUploadedImage ? processed.enhancedBytes : processed.croppedRegionBytes;

      OcrRecognitionResult? ocr;
      String? pageDetectedReg;
      String? pageDetectedBarcode;
      try {
        ocr = await ref.read(ocrServiceProvider).recognizeFromBytes(
              imageBytes: primaryOcrBytes,
              valueType: session.valueType,
              staffHandwritingCorrections: corrections,
              knownRegisterNumbers: knownRegs,
            );
        // If live camera crop missed the mark or register number, retry on full enhanced image
        if (!fromUploadedImage &&
            (ocr.filteredValue.isEmpty ||
                ocr.detectedRegisterNumber == null ||
                ocr.detectedBarcode == null)) {
          final fullPageOcr =
              await ref.read(ocrServiceProvider).recognizeFromBytes(
                    imageBytes: processed.enhancedBytes,
                    valueType: session.valueType,
                    staffHandwritingCorrections: corrections,
                    knownRegisterNumbers: knownRegs,
                  );
          pageDetectedReg = fullPageOcr.detectedRegisterNumber;
          pageDetectedBarcode = fullPageOcr.detectedBarcode;
          if (ocr.filteredValue.isEmpty && fullPageOcr.filteredValue.isNotEmpty) {
            ocr = fullPageOcr;
          }
        }
      } catch (_) {
        // ML Kit channel may not be bound on desktop/headless tests.
        ocr = null;
      }

      if (ocr == null || ocr.filteredValue.isEmpty) {
        if (isSample) {
          ocr = _singleSampleOcrFallback();
        } else if (autoSaveMode) {
          if (mounted) {
            setState(() {
              _autoStatusIsSuccess = false;
              _autoStatusMessage =
                  'Scanning... align mark & register no inside box';
            });
          }
          return;
        } else {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'No mark digits detected clearly — adjust selection box or enter manually.',
                ),
              ),
            );
          }
          ocr = OcrRecognitionResult(
            rawText: ocr?.rawText ?? '',
            filteredValue: '',
            detectedRegisterNumber:
                ocr?.detectedRegisterNumber ?? pageDetectedReg,
            detectedBarcode: ocr?.detectedBarcode ?? pageDetectedBarcode,
            digitConfidences: const [],
            overallConfidence: 0.0,
          );
        }
      }

      // Never substitute a hardcoded/first roster student if OCR did not detect a register number
      final regNo = ocr.detectedRegisterNumber ?? pageDetectedReg ?? '';
      final barcode = ocr.detectedBarcode ?? pageDetectedBarcode;

      final isDup = regNo.isNotEmpty &&
          (ref.read(validationEngineProvider).isDuplicateBooklet(
                registerNumber: regNo,
                bookletBarcode: barcode,
                existingResults: ws.activeSessionResults,
              ) ||
              _batchQueue.any(
                (q) => q.registerNumber.toUpperCase() == regNo.toUpperCase(),
              ));

      if (!mounted) return;
      setState(() => _isProcessing = false);

      if (autoSaveMode && !_rapidBatchMode) {
        final subject = ws.subjects.cast<Subject?>().firstWhere(
              (s) => s?.id == session.subjectId,
              orElse: () => ws.subjects.isNotEmpty ? ws.subjects.first : null,
            );
        final validationOutcome = ref.read(validationEngineProvider).validateValue(
              rawValue: ocr.filteredValue,
              valueType: session.valueType,
              maxMarks: subject?.maxMarks ?? 100.0,
            );
        final hasLowConf = ocr.overallConfidence < 0.78 ||
            ocr.digitConfidences.any((d) => d.isLowConfidence);
        final sig =
            '${regNo.trim().toUpperCase()}|${validationOutcome.normalizedValue}';

        if (isDup || sig == _lastAutoSavedSignature) {
          if (mounted) {
            setState(() {
              _autoStatusIsSuccess = false;
              _autoStatusMessage =
                  'Already in Excel: $regNo (${validationOutcome.normalizedValue})';
            });
          }
          return;
        }

        if (regNo.isNotEmpty && validationOutcome.isValid && !hasLowConf) {
          final upperVal = validationOutcome.normalizedValue.toUpperCase();
          final status = switch (upperVal) {
            'AB' => MarkSpecialStatus.absent,
            'MP' => MarkSpecialStatus.malpractice,
            'WH' => MarkSpecialStatus.withheld,
            _ => MarkSpecialStatus.normal,
          };
          final saved = await ref
              .read(workspaceProvider.notifier)
              .confirmAndSaveScanResult(
                registerNumber: regNo,
                rawOcrText: ocr.rawText,
                confirmedValue: validationOutcome.normalizedValue,
                specialStatus: status,
                digitConfidences: ocr.digitConfidences,
                overallConfidence: ocr.overallConfidence,
                croppedProofBytes: proofBytes,
                bookletBarcode: barcode,
                questionWiseMarks: ocr.detectedQuestionMarks,
              );
          _lastAutoSavedSignature = sig;
          HapticFeedback.heavyImpact();
          if (settings.autoVoiceConfirm) {
            ref.read(ttsVoiceServiceProvider).speakConfirmation(
                  registerNumber: regNo,
                  value: validationOutcome.normalizedValue,
                  languageCode: ref.read(localeProvider).languageCode,
                );
          }
          if (mounted) {
            final col = session.targetColumn;
            setState(() {
              _autoStatusIsSuccess = true;
              _autoStatusMessage =
                  'Auto-saved $regNo → ${validationOutcome.normalizedValue} to Excel (Col $col) ✓';
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 3),
                backgroundColor: AppTheme.accent,
                content: Text(
                  'Auto-saved $regNo → ${validationOutcome.normalizedValue} to Excel (Col $col)',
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
        // Low confidence, out-of-range, or missing register no falls through to ResultBottomSheet once.
      }

      if (_rapidBatchMode) {
        if (regNo.isEmpty) {
          // Missing register number cannot be queued silently without user input
          _isOverlayOpen = true;
          try {
            await showMobileBottomSheet(
              context: context,
              builder: (_) => ResultBottomSheet(
                initialRegisterNumber: regNo,
                rawOcrText: ocr!.rawText,
                detectedValue: ocr.filteredValue,
                digitConfidences: ocr.digitConfidences,
                overallConfidence: ocr.overallConfidence,
                croppedProofBytes: proofBytes,
                bookletBarcode: barcode,
                questionWiseMarks: ocr.detectedQuestionMarks,
                isDuplicate: isDup,
                onRetake: () {},
              ),
            );
          } finally {
            _isOverlayOpen = false;
          }
          return;
        }
        setState(() {
          _batchQueue.add(
            _QueuedBatchScan(
              registerNumber: regNo,
              rawOcrText: ocr!.rawText,
              confirmedValue: ocr.filteredValue,
              digitConfidences: ocr.digitConfidences,
              overallConfidence: ocr.overallConfidence,
              croppedProofBytes: proofBytes,
              bookletBarcode: barcode,
              questionWiseMarks: ocr.detectedQuestionMarks,
              isDuplicate: isDup,
            ),
          );
        });
        if (settings.autoVoiceConfirm) {
          ref.read(ttsVoiceServiceProvider).speakConfirmation(
                registerNumber: regNo,
                value: ocr.filteredValue,
                languageCode: ref.read(localeProvider).languageCode,
              );
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              'Queued $regNo → ${ocr.filteredValue} (${_batchQueue.length} in batch)',
            ),
          ),
        );
        return;
      }

      _isOverlayOpen = true;
      try {
        await showMobileBottomSheet(
          context: context,
          builder: (_) => ResultBottomSheet(
            initialRegisterNumber: regNo,
            rawOcrText: ocr!.rawText,
            detectedValue: ocr.filteredValue,
            digitConfidences: ocr.digitConfidences,
            overallConfidence: ocr.overallConfidence,
            croppedProofBytes: proofBytes,
            bookletBarcode: barcode,
            questionWiseMarks: ocr.detectedQuestionMarks,
            isDuplicate: isDup,
            onRetake: () {},
          ),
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

  bool _canAutoSaveTableGrid(
    DetectedTableGrid grid,
    int regColIdx,
    int markColIdx,
  ) {
    if (grid.cells.isEmpty || grid.colCount < 2) return false;
    var validRows = 0;
    var confSum = 0.0;
    var confCount = 0;
    for (var r = 0; r < grid.cells.length; r++) {
      final row = grid.cells[r];
      if (row.isEmpty) continue;
      final reg = regColIdx < row.length ? row[regColIdx].trim() : '';
      final mark = markColIdx < row.length ? row[markColIdx].trim() : '';
      if (reg.isNotEmpty && double.tryParse(mark) != null) {
        validRows++;
      }
      if (r < grid.cellConfidences.length) {
        for (final c in grid.cellConfidences[r]) {
          confSum += c;
          confCount++;
        }
      }
    }
    final avgConf = confCount == 0 ? 0.0 : confSum / confCount;
    return validRows > 0 && avgConf >= 0.78;
  }

  Uint8List _buildSingleSampleBytes() {
    return ImageProcessingService.generateSampleBookletImage(
      registerNumber: '24CS001',
      markText: '85',
    );
  }

  OcrRecognitionResult _singleSampleOcrFallback() {
    const sampleReg = '24CS001';
    const sampleMark = '85';
    return OcrRecognitionResult(
      rawText: sampleMark,
      filteredValue: sampleMark,
      detectedRegisterNumber: sampleReg,
      digitConfidences: ref
          .read(ocrServiceProvider)
          .scoreCharacterConfidences(sampleMark, rawSource: sampleMark),
      overallConfidence: 0.94,
    );
  }

  Future<void> _pickFromGallery() async {
    _isOverlayOpen = true;
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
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
        fromAutoCapture: _autoCapture,
        fromUploadedImage: true,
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
                        'Rapid Batch Queue (${_batchQueue.length})',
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
                    final lowConf = item.overallConfidence < 0.78;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SmartCard(
                        borderColor: item.isDuplicate || lowConf
                            ? AppTheme.danger
                            : null,
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.registerNumber,
                                    style:
                                        Theme.of(ctx).textTheme.titleMedium,
                                  ),
                                  Text(
                                    'Conf: ${(item.overallConfidence * 100).round()}%'
                                    '${item.isDuplicate ? " • DUPLICATE" : ""}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: lowConf || item.isDuplicate
                                          ? AppTheme.danger
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 72,
                              child: TextFormField(
                                initialValue: item.confirmedValue,
                                textAlign: TextAlign.center,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  labelText: 'Mark',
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
                              'Saved $count batch booklets to Excel & AES-256 Vault!',
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.done_all_rounded),
                    label: Text(
                      'Save All ${_batchQueue.length} to Excel & Vault',
                    ),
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
      final upper = item.confirmedValue.trim().toUpperCase();
      final status = switch (upper) {
        'AB' => MarkSpecialStatus.absent,
        'MP' => MarkSpecialStatus.malpractice,
        'WH' => MarkSpecialStatus.withheld,
        _ => MarkSpecialStatus.normal,
      };
      await notifier.confirmAndSaveScanResult(
        registerNumber: item.registerNumber,
        rawOcrText: item.rawOcrText,
        confirmedValue: item.confirmedValue,
        specialStatus: status,
        digitConfidences: item.digitConfidences,
        overallConfidence: item.overallConfidence,
        croppedProofBytes: item.croppedProofBytes,
        bookletBarcode: item.bookletBarcode,
        questionWiseMarks: item.questionWiseMarks,
      );
      saved++;
    }
    if (mounted) {
      setState(() => _batchQueue.clear());
    }
    return saved;
  }

  Future<void> _openOmrSheet() async {
    _isOverlayOpen = true;
    try {
      await showMobileBottomSheet(
        context: context,
        builder: (_) => const OmrGraderSheet(),
      );
    } finally {
      _isOverlayOpen = false;
    }
  }

  Future<void> _openTemplateDesigner() async {
    final session = ref.read(workspaceProvider).activeSession;
    _isOverlayOpen = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TemplateDesignerScreen(
            initialSubjectCode: session?.subjectId.replaceFirst('SUB-', '') ?? 'CS301',
            initialColumn: session?.targetColumn ?? 'C',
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
    final session = ws.activeSession;
    final excelSvc = ref.watch(excelServiceProvider);

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            // 1. Live Camera Preview (aspect-correct cover) or Permission / Simulator View
            Positioned.fill(
              child: _permissionStatus != AppPermissionStatus.granted
                  ? ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: EmptyStateView(
                        icon: Icons.no_photography_rounded,
                        title: 'Camera Permission Needed',
                        subtitle:
                            'Allow camera access to scan answer booklets, or run a sample/gallery scan.',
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
                      ? _NativeCameraViewport(controller: _cameraController!)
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
                          : _OfflinePreviewBackdrop(darkHallMode: _darkHallMode),
            ),

            // 2. Tap-to-Focus + Live Auto-Detected Booklet Outline + Draggable Selection Box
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
                        // Outer auto-detected booklet guide frame
                        Positioned(
                          left: w * 0.06,
                          top: h * 0.14,
                          width: w * 0.88,
                          height: h * 0.68,
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: AppTheme.accent.withValues(alpha: 0.7),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Tap-to-Focus indicator ring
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
                        // Draggable Area-Selection Box (OCR reads ONLY this area)
                        Positioned(
                          left: left,
                          top: top,
                          width: width,
                          height: height,
                          child: GestureDetector(
                            onPanUpdate: (details) {
                              final nextLeft = ((left + details.delta.dx) / w)
                                  .clamp(0.05, 0.85 - rect.width);
                              final nextTop = ((top + details.delta.dy) / h)
                                  .clamp(0.12, 0.82 - rect.height);
                              ref.read(workspaceProvider.notifier).setSelectedArea(
                                    rect.copyWith(left: nextLeft, top: nextTop),
                                  );
                            },
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppTheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.amberAccent,
                                  width: 2.5,
                                ),
                              ),
                              child: Stack(
                                children: [
                                  Positioned(
                                    left: 8,
                                    top: 6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black87,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'OCR Area • Col ${session?.targetColumn ?? 'C'}',
                                        style: const TextStyle(
                                          color: Colors.amberAccent,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                  // Bottom-right resize handle
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: GestureDetector(
                                      onPanUpdate: (d) {
                                        final nextW = ((width + d.delta.dx) / w)
                                            .clamp(0.22, 0.90);
                                        final nextH = ((height + d.delta.dy) / h)
                                            .clamp(0.10, 0.65);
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
                                        width: 28,
                                        height: 28,
                                        decoration: const BoxDecoration(
                                          color: Colors.amberAccent,
                                          borderRadius: BorderRadius.only(
                                            topLeft: Radius.circular(8),
                                            bottomRight: Radius.circular(10),
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.open_in_full_rounded,
                                          size: 16,
                                          color: Colors.black,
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

            // 3. Top Control Bar: Batch Counter, Mode, Rapid Batch, Zoom, OMR, Template, Flash, Dark-Hall, Undo
            Positioned(
              left: 12,
              right: 12,
              top: 10,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    StatusPill(
                      label:
                          '${session?.scannedCount ?? 0}/${session?.totalExpected ?? 0}',
                      color: Colors.white,
                      icon: Icons.layers_rounded,
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () async {
                        final selectedMode =
                            await showMobilePickerSheet<ScanMode>(
                          context: context,
                          title: 'Select Scan Mode',
                          headerIcon: Icons.tune_rounded,
                          selectedValue: session?.mode ?? ScanMode.booklet,
                          options: ScanMode.values
                              .map(
                                (m) => MobilePickerOption<ScanMode>(
                                  value: m,
                                  label: m.label,
                                  icon: switch (m) {
                                    ScanMode.booklet => Icons.menu_book_rounded,
                                    ScanMode.table => Icons.grid_on_rounded,
                                    ScanMode.singleValue => Icons.pin_rounded,
                                  },
                                ),
                              )
                              .toList(),
                        );
                        if (selectedMode != null && mounted) {
                          await ref
                              .read(workspaceProvider.notifier)
                              .updateActiveMode(selectedMode);
                        }
                      },
                      child: StatusPill(
                        label: session?.mode.label ?? 'Booklet',
                        color: AppTheme.accent,
                        icon: Icons.tune_rounded,
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _rapidBatchMode = !_rapidBatchMode;
                          if (_rapidBatchMode && _autoCapture) {
                            _autoCapture = false;
                            _autoCaptureTimer?.cancel();
                            _autoStatusMessage = null;
                          }
                        });
                      },
                      child: StatusPill(
                        label: _rapidBatchMode
                            ? 'Batch (${_batchQueue.length})'
                            : 'Single',
                        color: _rapidBatchMode ? Colors.amber : Colors.white70,
                        icon: Icons.bolt_rounded,
                      ),
                    ),
                    if (_cameraReady && _maxZoom >= 1.4) ...[
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: _cycleZoom,
                        child: StatusPill(
                          label: '${_zoomLevel.toStringAsFixed(1)}x',
                          color: _zoomLevel > 1.05
                              ? Colors.amberAccent
                              : Colors.white,
                          icon: Icons.zoom_in_rounded,
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    if (excelSvc.canUndo)
                      IconButton.filledTonal(
                        tooltip: 'Undo last Excel save',
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          await excelSvc.undoLastWrite();
                          if (mounted) {
                            messenger.showSnackBar(
                              const SnackBar(content: Text('Undid last Excel write')),
                            );
                          }
                        },
                        icon: const Icon(Icons.undo_rounded),
                      ),
                    IconButton.filledTonal(
                      tooltip: 'OMR Auto-Grader',
                      onPressed: _openOmrSheet,
                      icon: const Icon(Icons.ballot_outlined),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Template Designer',
                      onPressed: _openTemplateDesigner,
                      icon: const Icon(Icons.crop_free_rounded),
                    ),
                    IconButton.filledTonal(
                      tooltip: l10n.t('flash'),
                      onPressed: _toggleFlash,
                      icon: Icon(
                        _flashOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                        color: _flashOn ? Colors.amber : null,
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: l10n.t('dark_hall'),
                      onPressed: () =>
                          setState(() => _darkHallMode = !_darkHallMode),
                      icon: Icon(
                        Icons.brightness_6_rounded,
                        color: _darkHallMode ? Colors.amberAccent : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 3b. Live Auto-Capture to Excel Status HUD
            if (_autoCapture || _autoStatusMessage != null)
              Positioned(
                left: 14,
                right: 14,
                top: 60,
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
                                'Auto Excel (${ws.excelPreview?.fileName ?? 'Sheet'} • Col ${session?.targetColumn ?? 'C'})',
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
              ),

            if (_batchQueue.isNotEmpty)
              Positioned(
                right: 14,
                bottom: 108,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.accent,
                  ),
                  onPressed: _openBatchReviewSheet,
                  icon: const Icon(Icons.playlist_add_check_rounded),
                  label: Text('Review Batch (${_batchQueue.length})'),
                ),
              ),

            // 4. Bottom Action Dock: Responsive mobile camera controls (zero overflow in EN/TA/LargeFont)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(24),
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
                    Expanded(
                      child: _DockActionTile(
                        icon: Icons.document_scanner_outlined,
                        label: 'Doc Scan',
                        onTap:
                            _isProcessing ? null : _launchMlKitDocumentScanner,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: GestureDetector(
                        onTap: _isProcessing ? null : () => _captureAndProcess(),
                        child: Container(
                          width: 66,
                          height: 66,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color:
                                _isProcessing ? Colors.grey : AppTheme.accent,
                            border: Border.all(color: Colors.white, width: 3.5),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.accent.withValues(alpha: 0.4),
                                blurRadius: 12,
                              ),
                            ],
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
                                  size: 28,
                                ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: _DockActionTile(
                        icon: Icons.science_outlined,
                        label: l10n.t('demo_sample'),
                        color: Colors.amberAccent,
                        onTap: _isProcessing
                            ? null
                            : () => _captureAndProcess(
                                  overrideBytes: _buildSingleSampleBytes(),
                                  isSample: true,
                                ),
                      ),
                    ),
                    Expanded(
                      child: _DockActionTile(
                        icon: _autoCapture
                            ? Icons.timer_rounded
                            : Icons.timer_off_outlined,
                        label: l10n.t('auto_capture'),
                        color: _autoCapture ? AppTheme.accent : Colors.white70,
                        isActive: _autoCapture,
                        onTap: _toggleAutoCapture,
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
  final bool isActive;
  final VoidCallback? onTap;

  const _DockActionTile({
    required this.icon,
    required this.label,
    this.color = Colors.white,
    this.isActive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: isActive
            ? BoxDecoration(
                color: color.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: color.withValues(alpha: 0.55)),
              )
            : null,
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

  const _OfflinePreviewBackdrop({required this.darkHallMode});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: darkHallMode
              ? const [Color(0xFF0F172A), Color(0xFF1E293B)]
              : const [Color(0xFF1E293B), Color(0xFF334155)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Center(
        child: Container(
          width: 260,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'ANSWER BOOKLET PREVIEW',
                style: TextStyle(
                  color: AppTheme.primary,
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                ),
              ),
              SizedBox(height: 12),
              Text(
                'REG: 24CS001',
                style: TextStyle(
                  color: Colors.black87,
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              SizedBox(height: 20),
              Text(
                'TOTAL MARK: 85',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                  fontSize: 28,
                ),
              ),
              SizedBox(height: 12),
              Text(
                'Tap Capture or Test Sample to run offline CV + OCR',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
