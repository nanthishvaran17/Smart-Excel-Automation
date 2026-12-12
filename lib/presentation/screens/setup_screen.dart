import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../domain/entities/academic.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';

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

  Future<void> _pickExcelFile() async {
    await ref.read(permissionServiceProvider).ensureStoragePermission();
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    if (picked != null && picked.files.single.path != null) {
      final path = picked.files.single.path!;
      await ref.read(workspaceProvider.notifier).loadWorkbookFromPath(path);
      if (!mounted) return;
      final preview = ref.read(workspaceProvider).excelPreview;
      setState(() {
        _excelPath = path;
        _sheetName = preview?.activeSheet ?? 'Marks';
      });
    }
  }

  Future<void> _createSampleSheet() async {
    final ws = ref.read(workspaceProvider);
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

    return Scaffold(
      appBar: AppBar(title: Text(l10n.t('setup_scan'))),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          // Step 1: Excel File Picker & Auto-Mapped Preview
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.t('pick_excel'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppTheme.s8),
                if (preview != null) ...[
                  StatusPill(
                    label:
                        '${preview.fileName} • ${preview.registerToRowIndex.length} students matched',
                    color: AppTheme.accent,
                    icon: Icons.check_circle_outline,
                  ),
                  const SizedBox(height: AppTheme.s8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _pickExcelFile,
                        icon: const Icon(Icons.upload_file_rounded),
                        label: const Text('Browse .xlsx'),
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _createSampleSheet,
                        icon: const Icon(Icons.table_chart_outlined),
                        label: const Text('Sample Sheet'),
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
                        decoration: InputDecoration(
                          labelText: l10n.t('select_column'),
                        ),
                        items: const ['B', 'C', 'D', 'E', 'F', 'G']
                            .map(
                              (col) => DropdownMenuItem(
                                value: col,
                                child: Text('Column $col'),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedColumn = v);
                        },
                      ),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: DropdownButtonFormField<ColumnValueType>(
                        initialValue: _valueType,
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

          // Step 4: Saved Area Templates
          if (ws.areaTemplates.isNotEmpty) ...[
            Text(
              l10n.t('saved_templates'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppTheme.s8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: ws.areaTemplates
                  .map(
                    (tpl) => ActionChip(
                      avatar: const Icon(Icons.bookmark_outline, size: 18),
                      label: Text('${tpl.name} (Col ${tpl.targetColumn})'),
                      onPressed: () => _applyTemplate(tpl),
                    ),
                  )
                  .toList(),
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
