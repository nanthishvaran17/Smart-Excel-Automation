import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_sheets_service.dart';
import '../../domain/entities/academic.dart';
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
  Subject? _selectedSubject;
  Exam? _selectedExam;
  late ScanMode _mode;
  String _selectedColumn = 'C';
  ColumnValueType _valueType = ColumnValueType.number;
  bool _isDualEntrySecondPass = false;
  bool _isLoadingExcel = false;
  String? _excelPath;
  String _sheetName = 'Marks';

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode ?? ScanMode.booklet;
    final ws = ref.read(workspaceProvider);
    if (ws.subjects.isNotEmpty) _selectedSubject = ws.subjects.first;
    if (ws.exams.isNotEmpty) _selectedExam = ws.exams.first;
    _excelPath = ws.excelPreview?.filePath ?? ws.activeSession?.excelFilePath;
    _sheetName = ws.excelPreview?.activeSheet ?? 'Marks';
  }

  Future<void> _pickNormalExcelFile() async {
    if (_isLoadingExcel) return;
    setState(() => _isLoadingExcel = true);
    try {
      final preview = await pickAndUploadExcelWorkbook(context, ref);
      if (preview != null && mounted) {
        setState(() {
          _excelPath = preview.filePath;
          _sheetName = preview.activeSheet;
          if (preview.suggestedMarkColumnLetter != null) {
            _selectedColumn = preview.suggestedMarkColumnLetter!;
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
                  Navigator.pop(ctx, 'sample');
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
                        Icons.table_chart_outlined,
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
                            'Generate 1-row sample Excel (24CS001)',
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
    } else if (choice == 'sample') {
      await _createSampleSheet();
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
              });
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: AppTheme.accent,
                  content: Text(
                    'Google Sheet loaded for ${outcome.config.googleEmail} '
                    '(${outcome.preview.registerToRowIndex.length} students)',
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
                    'Linked offline mirror for ${outcome.config.googleEmail}. '
                    'Marks will save locally & queue for Google sync.',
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
                      hintText: 'faculty@gmail.com',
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
                      hintText: 'Marks',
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

  Future<void> _createSampleSheet() async {
    final ws = ref.read(workspaceProvider);
    await ref.read(workspaceProvider.notifier).disconnectGoogleSheet();
    final path = await ref.read(excelServiceProvider).createSampleCollegeWorkbook(
          students: ws.students,
        );
    await ref.read(workspaceProvider.notifier).loadWorkbookFromPath(path);
    if (!mounted) return;
    setState(() {
      _excelPath = path;
      _sheetName = 'Marks';
    });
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
    final markRule = mappedRules.where(
      (r) => r.valueType == ColumnValueType.number,
    );
    setState(() {
      _mode = ScanMode.table;
      if (markRule.isNotEmpty) {
        _selectedColumn = markRule.first.excelColumnLetter;
        _valueType = markRule.first.valueType;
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
      text: '${_selectedSubject?.code ?? 'SUB'} Col $_selectedColumn',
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
            subjectCode: _selectedSubject?.code ?? 'CS301',
            targetColumn: _selectedColumn,
            valueType: _valueType,
            maxMarks: _selectedSubject?.maxMarks ?? 100,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved template "$name"')),
        );
      }
    }
  }

  Future<void> _startScanning() async {
    final ws = ref.read(workspaceProvider);
    final subject = _selectedSubject ?? ws.subjects.first;
    final exam = _selectedExam ?? ws.exams.first;
    var path = _excelPath;
    if (path == null || path.isEmpty) {
      path = await ref.read(excelServiceProvider).createSampleCollegeWorkbook(
            students: ws.students,
          );
    }

    await ref.read(workspaceProvider.notifier).createOrActivateSession(
          subject: subject,
          exam: exam,
          excelFilePath: path,
          sheetName: _sheetName,
          targetColumn: _selectedColumn,
          valueType: _valueType,
          mode: _mode,
          isDualEntrySecondPass: _isDualEntrySecondPass,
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
    final accessColor = switch (policy?.accessMode ?? SheetAccessMode.edit) {
      SheetAccessMode.edit => AppTheme.accent,
      SheetAccessMode.viewOnly => AppTheme.warning,
      SheetAccessMode.restricted => AppTheme.danger,
    };

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('setup_scan'))),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          // Step 1: Excel Source Picker (Normal .xlsx vs Google Account Excel)
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.t('pick_excel'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppTheme.s8),
                if (googleCfg != null) ...[
                  StatusPill(
                    label:
                        'Google Excel • ${googleCfg.googleEmail}${googleCfg.isOfflineMirror ? ' (Offline Mirror)' : ''}',
                    color: AppTheme.primary,
                    icon: Icons.cloud_done_outlined,
                  ),
                  const SizedBox(height: AppTheme.s8),
                ],
                if (preview != null) ...[
                  Row(
                    children: [
                      Expanded(
                        child: StatusPill(
                          label:
                              '${preview.fileName} • ${preview.registerToRowIndex.length} students matched',
                          color: AppTheme.accent,
                          icon: Icons.check_circle_outline,
                        ),
                      ),
                      const SizedBox(width: 6),
                      TextButton.icon(
                        onPressed: () =>
                            showExcelWorkbookPreviewSheet(context, preview),
                        icon: const Icon(Icons.visibility_outlined, size: 18),
                        label: const Text('Preview'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s8),
                ],
                if (policy != null) ...[
                  Row(
                    children: [
                      Expanded(
                        child: StatusPill(
                          label:
                              '${policy.accessMode.label} • Owner: ${policy.ownerName}',
                          color: accessColor,
                          icon: policy.accessMode == SheetAccessMode.edit
                              ? Icons.edit_outlined
                              : Icons.lock_outline_rounded,
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () => showSheetAccessDialog(context, ref),
                        icon: const Icon(Icons.admin_panel_settings_outlined, size: 18),
                        label: const Text('Access & Owner'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s8),
                ],
                if (preview != null && preview.sheetNames.length > 1) ...[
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
                              if (updated.suggestedMarkColumnLetter != null) {
                                _selectedColumn =
                                    updated.suggestedMarkColumnLetter!;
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
                    onPressed: _showExcelSourcePopup,
                    icon: const Icon(Icons.table_view_rounded),
                    label: Text(l10n.t('choose_excel_source')),
                  ),
                ),
                const SizedBox(height: AppTheme.s8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed:
                            _isLoadingExcel ? null : _pickNormalExcelFile,
                        icon: _isLoadingExcel
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.upload_file_rounded),
                        label: Text(
                          _isLoadingExcel ? 'Loading...' : 'Local .xlsx / .csv',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _showGoogleAccountSheetDialog,
                        icon: const Icon(Icons.cloud_sync_rounded),
                        label: const Text('Google Sheet'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Step 2: Mode, Subject & Exam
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
                    segments: const [
                      ButtonSegment(
                        value: ScanMode.booklet,
                        label: Text('Booklet'),
                        icon: Icon(Icons.menu_book_rounded),
                      ),
                      ButtonSegment(
                        value: ScanMode.table,
                        label: Text('Table'),
                        icon: Icon(Icons.grid_on_rounded),
                      ),
                      ButtonSegment(
                        value: ScanMode.singleValue,
                        label: Text('Single'),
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
                MobilePickerField(
                  label: l10n.t('select_subject'),
                  prefixIcon: Icons.book_outlined,
                  valueText: _selectedSubject != null
                      ? '${_selectedSubject!.code} - ${_selectedSubject!.name}'
                      : 'Choose Subject',
                  onTap: () async {
                    final s = await showMobilePickerSheet<Subject>(
                      context: context,
                      title: l10n.t('select_subject'),
                      headerIcon: Icons.book_outlined,
                      selectedValue: _selectedSubject,
                      options: ws.subjects
                          .map(
                            (sub) => MobilePickerOption<Subject>(
                              value: sub,
                              label: '${sub.code} - ${sub.name}',
                              subtitle:
                                  'Max ${sub.maxMarks.toInt()} • Pass ${sub.passMarks.toInt()}',
                            ),
                          )
                          .toList(),
                    );
                    if (s != null && mounted) {
                      setState(() => _selectedSubject = s);
                    }
                  },
                ),
                const SizedBox(height: AppTheme.s16),
                MobilePickerField(
                  label: l10n.t('select_exam'),
                  prefixIcon: Icons.event_note_outlined,
                  valueText: _selectedExam?.name ?? 'Choose Exam',
                  onTap: () async {
                    final e = await showMobilePickerSheet<Exam>(
                      context: context,
                      title: l10n.t('select_exam'),
                      headerIcon: Icons.event_note_outlined,
                      selectedValue: _selectedExam,
                      options: ws.exams
                          .map(
                            (ex) => MobilePickerOption<Exam>(
                              value: ex,
                              label: ex.name,
                              subtitle: '${ex.examType} • ${ex.academicYear}',
                            ),
                          )
                          .toList(),
                    );
                    if (e != null && mounted) {
                      setState(() => _selectedExam = e);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Step 3: Target Column, Value Type & Dual-Entry Check
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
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
                const SizedBox(height: AppTheme.s8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Dual-Entry Verification (2nd Pass)'),
                  subtitle: const Text(
                    'Flags mismatch against another staff member\'s scan',
                  ),
                  value: _isDualEntrySecondPass,
                  onChanged: (v) =>
                      setState(() => _isDualEntrySecondPass = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Step 4: Saved Area & Table Templates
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

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _saveTemplateDialog,
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: Text(
                    l10n.t('save_as_template'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.s8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TemplateDesignerScreen(
                          initialSubjectCode: _selectedSubject?.code ?? 'CS301',
                          initialColumn: _selectedColumn,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.crop_free_rounded),
                  label: const Text(
                    'Design Front-Page',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),
          FilledButton.icon(
            onPressed: _startScanning,
            icon: const Icon(Icons.camera_alt_rounded),
            label: Text(l10n.t('launch_scanner')),
          ),
        ],
      ),
    );
  }
}
