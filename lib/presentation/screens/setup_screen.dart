import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../data/services/google_sheets_service.dart';
import '../../domain/entities/academic.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import '../widgets/sheet_access_dialog.dart';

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
    await ref.read(permissionServiceProvider).ensureStoragePermission();
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['xlsx'],
    );
    if (picked != null && picked.path != null) {
      final path = picked.path!;
      await ref.read(workspaceProvider.notifier).disconnectGoogleSheet();
      await ref.read(workspaceProvider.notifier).loadWorkbookFromPath(path);
      if (!mounted) return;
      final preview = ref.read(workspaceProvider).excelPreview;
      setState(() {
        _excelPath = path;
        _sheetName = preview?.activeSheet ?? 'Marks';
      });
    }
  }

  Future<void> _showExcelSourcePopup() async {
    final l10n = AppLocalizations.of(context);
    final googleCfg = ref.read(workspaceProvider).googleExcelConfig;

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.table_view_rounded, color: AppTheme.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.t('choose_excel_source'))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.t('excel_source_prompt'),
              style: Theme.of(ctx).textTheme.bodyMedium,
            ),
            const SizedBox(height: AppTheme.s16),
            SmartCard(
              onTap: () => Navigator.pop(ctx, 'normal'),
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
              onTap: () => Navigator.pop(ctx, 'google'),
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
              onTap: () => Navigator.pop(ctx, 'sample'),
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
                          'Generate offline demo sheet (CS301)',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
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
    final existing = ref.read(workspaceProvider).googleExcelConfig;
    final emailCtrl = TextEditingController(
      text: existing?.googleEmail ?? '',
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

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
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

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.cloud_sync_rounded, color: AppTheme.accent),
                SizedBox(width: 8),
                Expanded(child: Text('Connect Google Account Excel')),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enter your Google account email and the Google Sheet link or ID. '
                    'Public/shared sheets download directly; private sheets can use an OAuth token or offline mirror.',
                    style: Theme.of(ctx).textTheme.bodySmall,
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
                ],
              ),
            ),
            actions: [
              if (existing != null)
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
              TextButton(
                onPressed: isBusy ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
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
            ],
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
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save Area & Column Template'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(labelText: 'Template Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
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
                  StatusPill(
                    label:
                        '${preview.fileName} • ${preview.registerToRowIndex.length} students matched',
                    color: AppTheme.accent,
                    icon: Icons.check_circle_outline,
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
                  DropdownButtonFormField<String>(
                    initialValue: preview.sheetNames.contains(_sheetName)
                        ? _sheetName
                        : preview.sheetNames.first,
                    decoration: const InputDecoration(
                      labelText: 'Worksheet Tab',
                      prefixIcon: Icon(Icons.tab_outlined),
                    ),
                    items: preview.sheetNames
                        .map(
                          (s) => DropdownMenuItem(value: s, child: Text(s)),
                        )
                        .toList(),
                    onChanged: (sheet) async {
                      if (sheet == null) return;
                      setState(() => _sheetName = sheet);
                      if (_excelPath != null) {
                        await ref
                            .read(workspaceProvider.notifier)
                            .loadWorkbookFromPath(_excelPath!);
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
                        onPressed: _pickNormalExcelFile,
                        icon: const Icon(Icons.upload_file_rounded),
                        label: const Text('Local .xlsx'),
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
                SegmentedButton<ScanMode>(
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
                  onSelectionChanged: (v) => setState(() => _mode = v.first),
                ),
                const SizedBox(height: AppTheme.s16),
                DropdownButtonFormField<Subject>(
                  initialValue: _selectedSubject,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: l10n.t('select_subject')),
                  items: ws.subjects
                      .map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text('${s.code} - ${s.name}'),
                        ),
                      )
                      .toList(),
                  onChanged: (s) => setState(() => _selectedSubject = s),
                ),
                const SizedBox(height: AppTheme.s16),
                DropdownButtonFormField<Exam>(
                  initialValue: _selectedExam,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: l10n.t('select_exam')),
                  items: ws.exams
                      .map(
                        (e) => DropdownMenuItem(
                          value: e,
                          child: Text(e.name),
                        ),
                      )
                      .toList(),
                  onChanged: (e) => setState(() => _selectedExam = e),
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
                      child: DropdownButtonFormField<String>(
                        initialValue: _selectedColumn,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: l10n.t('select_column'),
                        ),
                        items: List.generate(26, (idx) {
                          final col = String.fromCharCode(65 + idx);
                          final header = (preview != null && idx < preview.headers.length)
                              ? preview.headers[idx].trim()
                              : '';
                          final label = header.isEmpty
                              ? 'Column $col'
                              : 'Col $col • $header';
                          return DropdownMenuItem(
                            value: col,
                            child: Text(
                              label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedColumn = v);
                        },
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: DropdownButtonFormField<ColumnValueType>(
                        initialValue: _valueType,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: l10n.t('value_type'),
                        ),
                        items: ColumnValueType.values
                            .map(
                              (t) => DropdownMenuItem(
                                value: t,
                                child: Text(
                                  t.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _valueType = v);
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

          OutlinedButton.icon(
            onPressed: _saveTemplateDialog,
            icon: const Icon(Icons.bookmark_add_outlined),
            label: Text(l10n.t('save_as_template')),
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
