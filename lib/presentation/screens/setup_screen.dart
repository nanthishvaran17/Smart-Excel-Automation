import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_automation_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_sheets_service.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/excel_preview_sheet.dart';
import '../widgets/google_drive_picker_sheet.dart';
import '../widgets/sheet_access_dialog.dart';
import 'template_designer_screen.dart';

class SetupScreen extends ConsumerStatefulWidget {
  final ScanMode? initialMode;

  const SetupScreen({super.key, this.initialMode});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  late ScanMode _mode;
  String _selectedColumn = 'C';
  ColumnValueType _valueType = ColumnValueType.text;
  bool _isLoadingExcel = false;
  String? _excelPath;
  String _sheetName = 'Sheet1';
  late TextEditingController _sessionTitleCtrl;

  @override
  void initState() {
    super.initState();
    final ws = ref.read(workspaceProvider);
    _mode = widget.initialMode ?? ws.activeSession?.mode ?? ScanMode.table;
    _excelPath = ws.excelPreview?.filePath ?? ws.activeSession?.excelFilePath;
    _sheetName = ws.excelPreview?.activeSheet ?? ws.activeSession?.sheetName ?? 'Sheet1';
    _selectedColumn = ws.excelPreview?.suggestedTargetColumnLetter ??
        ws.activeSession?.targetColumn ??
        'C';
    _sessionTitleCtrl = TextEditingController(
      text: ws.excelPreview != null
          ? ExcelService.cleanDisplayTitle(ws.excelPreview!.fileName)
          : 'Quick Scan Sheet',
    );
  }

  @override
  void dispose() {
    _sessionTitleCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickNormalExcelFile() async {
    if (_isLoadingExcel) return;
    setState(() => _isLoadingExcel = true);
    try {
      final preview = await pickAndUploadExcelWorkbook(
        context,
        ref,
        activateOnCurrentSession: true,
      );
      if (preview != null && mounted) {
        setState(() {
          _excelPath = preview.filePath;
          _sheetName = preview.activeSheet;
          _sessionTitleCtrl.text =
              ExcelService.cleanDisplayTitle(preview.fileName);
          if (preview.suggestedTargetColumnLetter != null) {
            _selectedColumn = preview.suggestedTargetColumnLetter!;
          }
        });
      }
    } finally {
      if (mounted) setState(() => _isLoadingExcel = false);
    }
  }

  Future<void> _showExcelSourcePopup() async {
    final l10n = AppLocalizations.of(context);
    final googleCfg = ref.read(workspaceProvider).googleExcelConfig;

    final choice = await showMobileBottomSheet<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.table_view_rounded, color: AppTheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.t('choose_excel_source'),
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                l10n.t('excel_source_prompt'),
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: AppTheme.s16),
              SmartCard(
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.pop(ctx, 'normal');
                },
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.folder_open_rounded,
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.t('normal_excel'),
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                          Text(
                            l10n.t('normal_excel_sub'),
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
              const SizedBox(height: AppTheme.s8),
              SmartCard(
                borderColor: AppTheme.accent.withValues(alpha: 0.6),
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.pop(ctx, 'google');
                },
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.cloud_sync_rounded,
                        color: AppTheme.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.t('google_excel'),
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                          Text(
                            googleCfg != null
                                ? 'Connected: ${googleCfg.googleEmail}'
                                : l10n.t('google_excel_sub'),
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
              const SizedBox(height: AppTheme.s8),
              SmartCard(
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.pop(ctx, 'new_sheet');
                },
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.add_box_outlined,
                        color: Color(0xFF7C3AED),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.t('create_sample_excel'),
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                          Text(
                            'Create a fresh Excel / Google Sheet with custom columns',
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
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == 'normal') {
      await _pickNormalExcelFile();
    } else if (choice == 'google') {
      await _showGoogleAccountSheetDialog();
    } else if (choice == 'new_sheet') {
      await _createNewSheetDialog();
    }
  }

  Future<void> _showGoogleAccountSheetDialog() async {
    final ws = ref.read(workspaceProvider);
    final existing = ws.googleExcelConfig;
    final googleAcc = ws.googleAccount;
    final emailCtrl = TextEditingController(
      text: existing?.googleEmail ?? googleAcc?.email ?? '',
    );
    final urlCtrl = TextEditingController(
      text: existing?.sheetUrl ?? '',
    );
    final tabCtrl = TextEditingController(
      text: existing?.sheetName ?? '',
    );
    final tokenCtrl = TextEditingController(
      text: existing?.accessToken ?? '',
    );
    final webhookCtrl = TextEditingController(
      text: existing?.appsScriptWebhookUrl ?? '',
    );

    String? errorMsg;
    bool allowOfflineMirror = false;
    bool isBusy = false;

    await showMobileBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> connectCloud() async {
            setDialogState(() {
              isBusy = true;
              errorMsg = null;
            });
            try {
              final outcome = await ref
                  .read(workspaceProvider.notifier)
                  .connectGoogleSheet(
                    googleEmail: emailCtrl.text,
                    sheetUrlOrId: urlCtrl.text,
                    preferredSheetName: tabCtrl.text,
                    accessToken: tokenCtrl.text,
                    appsScriptWebhookUrl: webhookCtrl.text,
                  );
              if (!mounted || !ctx.mounted) return;
              setState(() {
                _excelPath = outcome.config.localMirrorPath;
                _sheetName = outcome.preview.activeSheet;
                _sessionTitleCtrl.text =
                    ExcelService.cleanDisplayTitle(outcome.preview.fileName);
              });
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AppTheme.accent,
                  content: Text(
                    'Google Sheet loaded for ${outcome.config.googleEmail} '
                    '(${outcome.preview.totalDataRows} rows)',
                  ),
                ),
              );
            } on GoogleSheetConnectionException catch (e) {
              setDialogState(() {
                isBusy = false;
                errorMsg = e.message;
                allowOfflineMirror = e.isOffline || e.requiresAuthOrSharing;
              });
            } catch (e) {
              setDialogState(() {
                isBusy = false;
                errorMsg = 'Could not load Google Sheet: $e';
                allowOfflineMirror = true;
              });
            }
          }

          Future<void> linkOfflineMirror() async {
            setDialogState(() {
              isBusy = true;
              errorMsg = null;
            });
            try {
              final outcome = await ref
                  .read(workspaceProvider.notifier)
                  .createOfflineGoogleMirror(
                    googleEmail: emailCtrl.text,
                    sheetUrlOrId: urlCtrl.text,
                    preferredSheetName: tabCtrl.text,
                    accessToken: tokenCtrl.text,
                    appsScriptWebhookUrl: webhookCtrl.text,
                  );
              if (!mounted || !ctx.mounted) return;
              setState(() {
                _excelPath = outcome.config.localMirrorPath;
                _sheetName = outcome.preview.activeSheet;
              });
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Linked offline mirror for ${outcome.config.googleEmail}.',
                  ),
                ),
              );
            } on GoogleSheetConnectionException catch (e) {
              setDialogState(() {
                isBusy = false;
                errorMsg = e.message;
              });
            }
          }

          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.86,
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
                      const Icon(Icons.cloud_sync_rounded, color: AppTheme.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Connect Google Account Excel',
                          style: Theme.of(ctx).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: isBusy ? null : () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Sign in once with your Google Account to auto-browse Drive Sheets & .xlsx files, or paste a Google Sheet link below.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: isBusy
                          ? null
                          : () async {
                              final parentCtx = context;
                              Navigator.pop(ctx);
                              final outcome = await showGoogleDrivePickerSheet(
                                parentCtx,
                                ref,
                              );
                              if (outcome != null && mounted) {
                                setState(() {
                                  _excelPath = outcome.config.localMirrorPath;
                                  _sheetName = outcome.preview.activeSheet;
                                });
                              }
                            },
                      icon: const Icon(Icons.add_to_drive_rounded),
                      label: Text(
                        googleAcc != null
                            ? 'Browse Google Drive (${googleAcc.email})'
                            : 'Auto Sign-In with Google & Browse Drive',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Google Account Email',
                      hintText: 'name@gmail.com',
                      prefixIcon: Icon(Icons.account_circle_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Google Sheet URL or ID',
                      hintText: 'https://docs.google.com/spreadsheets/d/...',
                      prefixIcon: Icon(Icons.link_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: tabCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Sheet Tab Name (Optional)',
                      hintText: 'Sheet1',
                      prefixIcon: Icon(Icons.tab_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text(
                      'Private Sheet / Live Sync Options (Optional)',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    children: [
                      const SizedBox(height: 6),
                      TextField(
                        controller: tokenCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Google OAuth Access Token',
                          hintText: 'ya29.a0...',
                          prefixIcon: Icon(Icons.vpn_key_outlined),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: webhookCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Apps Script Web App URL (Live Write-Back)',
                          hintText: 'https://script.google.com/macros/s/.../exec',
                          prefixIcon: Icon(Icons.webhook_rounded),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.danger.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppTheme.danger.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            errorMsg!,
                            style: const TextStyle(
                              color: AppTheme.danger,
                              fontSize: 12.5,
                            ),
                          ),
                          if (allowOfflineMirror) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: isBusy ? null : linkOfflineMirror,
                                icon: const Icon(Icons.offline_pin_outlined),
                                label: const Text('Use Offline Linked Mirror (.xlsx)'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (existing != null) ...[
                        TextButton(
                          onPressed: isBusy
                              ? null
                              : () async {
                                  await ref
                                      .read(workspaceProvider.notifier)
                                      .disconnectGoogleSheet();
                                  if (ctx.mounted) Navigator.pop(ctx);
                                },
                          child: const Text(
                            'Disconnect',
                            style: TextStyle(color: AppTheme.danger),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: OutlinedButton(
                          onPressed: isBusy ? null : () => Navigator.pop(ctx),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          onPressed: isBusy ? null : connectCloud,
                          icon: isBusy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.cloud_download_rounded),
                          label: Text(isBusy ? 'Connecting...' : 'Connect & Load'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _createNewSheetDialog() async {
    final titleCtrl = TextEditingController(
      text: ExcelService.defaultSheetBaseName(),
    );
    final tabCtrl = TextEditingController(text: 'Sheet1');
    final headersCtrl = TextEditingController(text: 'ID, Item, Amount, Date');

    final confirmed = await showMobileBottomSheet<bool>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.add_box_outlined, color: AppTheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Create New Sheet',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Quick Real-Life Templates',
                style: Theme.of(ctx).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: ExcelTemplatePreset.presets
                    .map(
                      (preset) => ActionChip(
                        label: Text(preset.label),
                        onPressed: () {
                          titleCtrl.text = preset.defaultFileName;
                          tabCtrl.text = preset.defaultTabName;
                          headersCtrl.text = preset.headers.join(', ');
                        },
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Sheet Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: tabCtrl,
                decoration: const InputDecoration(labelText: 'Tab Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: headersCtrl,
                decoration: const InputDecoration(
                  labelText: 'Columns (comma separated)',
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Create Sheet'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed == true && mounted) {
      final headers = headersCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final preview = await ref
          .read(workspaceProvider.notifier)
          .createNewSheetWorkbook(
            title: titleCtrl.text.trim(),
            sheetName: tabCtrl.text.trim(),
            headers: headers,
          );
      if (!mounted) return;
      setState(() {
        _excelPath = preview.filePath;
        _sheetName = preview.activeSheet;
        _sessionTitleCtrl.text =
            ExcelService.cleanDisplayTitle(preview.fileName);
      });
    }
  }

  void _applyTemplate(AreaTemplate tpl) {
    setState(() {
      _selectedColumn = tpl.targetColumn;
      _valueType = tpl.valueType;
    });
    ref.read(workspaceProvider.notifier).setSelectedArea(tpl.area);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Loaded template "${tpl.name}"')),
    );
  }

  void _applyTableTemplate(TableTemplate tpl) {
    final mappedRules = tpl.excelMapping.detectedColumnToExcel.values;
    setState(() {
      _mode = ScanMode.table;
      if (mappedRules.isNotEmpty) {
        _selectedColumn = mappedRules.first.excelColumnLetter;
        _valueType = mappedRules.first.valueType;
      }
      if (tpl.excelMapping.sheetName.isNotEmpty) {
        _sheetName = tpl.excelMapping.sheetName;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Loaded table template "${tpl.name}"')),
    );
  }

  Future<void> _saveTemplateDialog() async {
    final ctrl = TextEditingController(
      text: 'Scan Box Col $_selectedColumn',
    );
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
              'Save Area & Column Template',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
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
                    onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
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
      await ref.read(workspaceProvider.notifier).saveAreaTemplate(
            name: name,
            targetColumn: _selectedColumn,
            valueType: _valueType,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved template "$name"')),
        );
      }
    }
  }

  Future<void> _startScanning() async {
    var path = _excelPath;
    if (path == null || path.isEmpty) {
      path = await ref.read(excelServiceProvider).createStarterWorkbook();
    }

    await ref.read(workspaceProvider.notifier).createOrActivateSession(
          title: _sessionTitleCtrl.text.trim().isEmpty
              ? 'Quick Scan Sheet'
              : _sessionTitleCtrl.text.trim(),
          excelFilePath: path,
          sheetName: _sheetName,
          targetColumn: _selectedColumn,
          valueType: _valueType,
          mode: _mode,
        );

    if (!mounted) return;
    ref.read(navIndexProvider.notifier).setIndex(1);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ws = ref.watch(workspaceProvider);
    final preview = ws.excelPreview;
    final googleCfg = ws.googleExcelConfig;
    final policy = ws.activeSheetPolicy;
    final scheme = Theme.of(context).colorScheme;
    final accessColor = switch (policy?.accessMode ?? SheetAccessMode.edit) {
      SheetAccessMode.edit => AppTheme.accent,
      SheetAccessMode.viewOnly => AppTheme.warning,
      SheetAccessMode.restricted => AppTheme.danger,
    };

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('setup_scan'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s16,
            AppTheme.s16,
            AppTheme.s16,
            AppTheme.s24,
          ),
          children: [
            // Step 1: Clean Destination Sheet Card
            SmartCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        l10n.t('pick_excel'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Spacer(),
                      if (policy != null)
                        InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => showSheetAccessDialog(context, ref),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: accessColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  policy.accessMode == SheetAccessMode.edit
                                      ? Icons.edit_outlined
                                      : Icons.lock_outline_rounded,
                                  size: 13,
                                  color: accessColor,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  policy.accessMode.label,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: accessColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (preview != null) ...[
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: (googleCfg != null
                                    ? AppTheme.accent
                                    : scheme.primary)
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            googleCfg != null
                                ? Icons.cloud_done_rounded
                                : Icons.table_chart_rounded,
                            color: googleCfg != null
                                ? AppTheme.accent
                                : scheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                preview.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              Text(
                                googleCfg != null
                                    ? '${preview.totalDataRows} rows • Google: ${googleCfg.googleEmail}'
                                    : '${preview.totalDataRows} rows • Local .xlsx',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Preview Sheet',
                          onPressed: () =>
                              showExcelWorkbookPreviewSheet(context, preview),
                          icon: const Icon(Icons.visibility_outlined),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                if (preview != null && preview.sheetNames.isNotEmpty) ...[
                  MobilePickerField(
                    label: 'Worksheet Tab',
                    prefixIcon: Icons.tab_outlined,
                    valueText: preview.sheetNames.contains(_sheetName)
                        ? _sheetName
                        : preview.sheetNames.first,
                    onTap: () async {
                      final sheet = await showMobilePickerSheet<String>(
                        context: context,
                        title: 'Select Worksheet Tab',
                        headerIcon: Icons.tab_outlined,
                        selectedValue: _sheetName,
                        options: preview.sheetNames
                            .map(
                              (s) => MobilePickerOption<String>(
                                value: s,
                                label: s,
                              ),
                            )
                            .toList(),
                      );
                      if (sheet == null || !mounted) return;
                      setState(() {
                        _sheetName = sheet;
                        _isLoadingExcel = true;
                      });
                      try {
                        if (_excelPath != null) {
                          final updated = await ref
                              .read(workspaceProvider.notifier)
                              .loadWorkbookFromPath(
                                _excelPath!,
                                preferredSheet: sheet,
                              );
                          if (mounted) {
                            setState(() {
                              _sheetName = updated.activeSheet;
                              if (updated.suggestedTargetColumnLetter != null) {
                                _selectedColumn =
                                    updated.suggestedTargetColumnLetter!;
                              }
                            });
                          }
                        }
                      } finally {
                        if (mounted) setState(() => _isLoadingExcel = false);
                      }
                    },
                  ),
                  const SizedBox(height: AppTheme.s8),
                ],
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: _isLoadingExcel ? null : _showExcelSourcePopup,
                    icon: _isLoadingExcel
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.table_view_rounded),
                    label: Text(
                      _isLoadingExcel
                          ? 'Loading...'
                          : l10n.t('choose_excel_source'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Step 2: Scan Mode & Session Name
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Scan Mode',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppTheme.s8),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ScanMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ScanMode.table,
                        label: Text('Table'),
                        icon: Icon(Icons.grid_on_rounded),
                      ),
                      ButtonSegment(
                        value: ScanMode.document,
                        label: Text('Form'),
                        icon: Icon(Icons.article_outlined),
                      ),
                      ButtonSegment(
                        value: ScanMode.singleValue,
                        label: Text('Cell'),
                        icon: Icon(Icons.pin_rounded),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _mode = v.first);
                    },
                  ),
                ),
                const SizedBox(height: AppTheme.s16),
                TextField(
                  controller: _sessionTitleCtrl,
                  decoration: InputDecoration(
                    labelText: 'Session / Sheet Label',
                    prefixIcon: const Icon(Icons.label_outline_rounded),
                    suffixIcon: _sessionTitleCtrl.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear',
                            onPressed: () => setState(() => _sessionTitleCtrl.clear()),
                            icon: const Icon(Icons.close_rounded, size: 18),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Step 3: Default Target Column & Value Type
          SmartCard(
            child: Row(
              children: [
                Expanded(
                  child: MobilePickerField(
                    label: l10n.t('select_column'),
                    valueText: 'Col $_selectedColumn',
                    onTap: () async {
                      final v = await showMobilePickerSheet<String>(
                        context: context,
                        title: l10n.t('select_column'),
                        headerIcon: Icons.view_column_outlined,
                        selectedValue: _selectedColumn,
                        options: List.generate(
                          math.max(26, preview?.headers.length ?? 26),
                          (idx) {
                            final col = ExcelService.indexToColumnLetter(idx);
                            final header = (preview != null &&
                                    idx < preview.headers.length)
                                ? preview.headers[idx].trim()
                                : '';
                            return MobilePickerOption<String>(
                              value: col,
                              label: header.isEmpty
                                  ? 'Column $col'
                                  : 'Col $col • $header',
                            );
                          },
                        ),
                      );
                      if (v != null && mounted) {
                        setState(() => _selectedColumn = v);
                      }
                    },
                  ),
                ),
                const SizedBox(width: AppTheme.s8),
                Expanded(
                  child: MobilePickerField(
                    label: l10n.t('value_type'),
                    valueText: _valueType.label,
                    onTap: () async {
                      final v = await showMobilePickerSheet<ColumnValueType>(
                        context: context,
                        title: l10n.t('value_type'),
                        headerIcon: Icons.tune_rounded,
                        selectedValue: _valueType,
                        options: ColumnValueType.values
                            .map(
                              (t) => MobilePickerOption<ColumnValueType>(
                                value: t,
                                label: t.label,
                              ),
                            )
                            .toList(),
                      );
                      if (v != null && mounted) {
                        setState(() => _valueType = v);
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          if (ws.areaTemplates.isNotEmpty || ws.tableTemplates.isNotEmpty) ...[
            Text(
              l10n.t('saved_templates'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppTheme.s8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ...ws.areaTemplates.map(
                  (tpl) => ActionChip(
                    avatar: const Icon(Icons.bookmark_outline, size: 18),
                    label: Text('${tpl.name} (Col ${tpl.targetColumn})'),
                    onPressed: () => _applyTemplate(tpl),
                  ),
                ),
                ...ws.tableTemplates.map(
                  (tpl) => ActionChip(
                    avatar: const Icon(Icons.grid_on_rounded, size: 18),
                    label: Text('${tpl.name} (${tpl.colDividers.length - 1} cols)'),
                    onPressed: () => _applyTableTemplate(tpl),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s16),
          ],

          FilledButton.icon(
            onPressed: _startScanning,
            icon: const Icon(Icons.camera_alt_rounded),
            label: Text(l10n.t('launch_scanner')),
          ),
          const SizedBox(height: AppTheme.s8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: _saveTemplateDialog,
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: const Text('Save Template'),
              ),
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => TemplateDesignerScreen(
                        initialColumn: _selectedColumn,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.crop_free_rounded, size: 18),
                label: const Text('Scan Box'),
              ),
            ],
          ),
        ],
        ),
      ),
    );
  }
}
