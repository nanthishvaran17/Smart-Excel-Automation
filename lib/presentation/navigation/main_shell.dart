import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../data/services/document_import_service.dart';
import '../../data/services/incoming_file_service.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../screens/files_screen.dart';
import '../screens/home_screen.dart';
import '../screens/profile_settings_screen.dart';
import '../screens/scan_screen.dart';
import '../widgets/biometric_lock_overlay.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/scan_to_sheet_popup.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell>
    with WidgetsBindingObserver {
  bool _wasBackgrounded = false;
  final Set<int> _visitedTabs = <int>{0};
  final IncomingFileService _incomingFileService = IncomingFileService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _incomingFileService.listenForIncoming(
      onFile: _handleIncomingExternalFile,
      onLink: _handleIncomingSharedLink,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initialLink =
          await _incomingFileService.consumeInitialIncomingLink();
      if (initialLink != null && mounted) {
        await _handleIncomingSharedLink(initialLink);
        return;
      }
      final initialPath =
          await _incomingFileService.consumeInitialIncomingFile();
      if (initialPath != null && mounted) {
        await _handleIncomingExternalFile(initialPath);
      }
    });
  }

  Future<void> _handleIncomingSharedLink(String rawLink) async {
    if (!mounted) return;
    try {
      final preview =
          await ref.read(workspaceProvider.notifier).openSharedLink(rawLink);
      if (mounted) {
        await showExcelWorkbookPreviewSheet(context, preview);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open shared link: $e')),
        );
      }
    }
  }

  Future<void> _handleIncomingExternalFile(String filePath) async {
    if (!mounted) return;
    final file = File(filePath);
    if (!await file.exists()) return;
    final fileName = p.basename(filePath);
    final bytes = await file.readAsBytes().catchError((_) => Uint8List(0));
    final isNativeSheet = DocumentImportService.isNativeSpreadsheet(
      fileName,
      bytes: bytes.isNotEmpty ? bytes : null,
    );
    if (!mounted) return;
    if (isNativeSheet) {
      final preview = await ref
          .read(workspaceProvider.notifier)
          .uploadWorkbookFromPickedFile(
            sourcePath: filePath,
            bytes: bytes.isNotEmpty ? bytes : null,
            originalFileName: fileName,
            activateOnCurrentSession: true,
          );
      if (mounted) {
        await showExcelWorkbookPreviewSheet(context, preview);
      }
      return;
    }

    final settings = ref.read(appSettingsProvider);
    final defaultNumbersOnly =
        ref.read(workspaceProvider).activeSession?.valueType ==
            ColumnValueType.number;
    final extraction = await ref.read(documentImportServiceProvider).extractFromFile(
          sourcePath: filePath,
          bytes: bytes.isNotEmpty ? bytes : null,
          originalFileName: fileName,
          ocrService: ref.read(ocrServiceProvider),
          tableDetector: ref.read(tableDetectorServiceProvider),
          aiVisionService: ref.read(aiVisionOcrServiceProvider),
          useAiVision: settings.useAiVisionOcr,
          numbersOnly: defaultNumbersOnly,
        );
    if (!mounted) return;
    if (!extraction.isDirectWorkbook) {
      await showScanToSheetPopup(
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
        confirmOpensExcel: true,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final auth = ref.read(authProvider);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!auth.isPromptingBiometric) {
        _wasBackgrounded = true;
      }
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      ref.read(authProvider.notifier).lockAppIfEnabled();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final index = ref.watch(navIndexProvider).clamp(0, 3);
    _visitedTabs.add(index);
    final auth = ref.watch(authProvider);

    return PopScope(
      canPop: index == 0 && !auth.isAppLocked,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || auth.isAppLocked) return;
        if (index != 0) {
          HapticFeedback.selectionClick();
          ref.read(navIndexProvider.notifier).setIndex(0);
        }
      },
      child: Stack(
        children: [
          Scaffold(
            body: IndexedStack(
              index: index,
              children: [
                const HomeScreen(),
                index == 1 ? const ScanScreen() : const SizedBox.shrink(),
                _visitedTabs.contains(2)
                    ? const FilesScreen(initialTab: 1)
                    : const SizedBox.shrink(),
                _visitedTabs.contains(3)
                    ? const ProfileSettingsScreen()
                    : const SizedBox.shrink(),
              ],
            ),
            bottomNavigationBar: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: Theme.of(context)
                        .colorScheme
                        .outlineVariant
                        .withValues(alpha: 0.7),
                    width: 0.8,
                  ),
                ),
              ),
              child: NavigationBar(
                selectedIndex: index.clamp(0, 3),
                onDestinationSelected: (next) {
                  HapticFeedback.selectionClick();
                  ref.read(navIndexProvider.notifier).setIndex(next);
                },
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.home_outlined),
                    selectedIcon: const Icon(Icons.home_rounded),
                    label: l10n.t('nav_home'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.document_scanner_outlined),
                    selectedIcon: const Icon(Icons.document_scanner_rounded),
                    label: l10n.t('nav_scan'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.table_chart_outlined),
                    selectedIcon: const Icon(Icons.table_chart_rounded),
                    label: l10n.t('nav_files'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.settings_outlined),
                    selectedIcon: const Icon(Icons.settings_rounded),
                    label: l10n.t('nav_profile'),
                  ),
                ],
              ),
            ),
          ),
          if (auth.isAppLocked)
            const Positioned.fill(child: BiometricLockOverlay()),
        ],
      ),
    );
  }
}
