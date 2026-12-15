import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_automation_service.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/sheet_copilot_service.dart';
import '../../data/services/voice_entry_service.dart';
import '../providers/app_providers.dart';
import 'excel_charts_sheet.dart';

Future<void> showSheetCopilotModal(
  BuildContext context, {
  required ExcelWorkbookPreview preview,
  required void Function(String searchFilter) onApplyFilter,
  required void Function(int sortCol, bool ascending) onApplySort,
}) {
  return showMobileBottomSheet<void>(
    context: context,
    builder: (_) => _SheetCopilotModal(
      preview: preview,
      onApplyFilter: onApplyFilter,
      onApplySort: onApplySort,
    ),
  );
}

class _SheetCopilotModal extends ConsumerStatefulWidget {
  final ExcelWorkbookPreview preview;
  final void Function(String searchFilter) onApplyFilter;
  final void Function(int sortCol, bool ascending) onApplySort;

  const _SheetCopilotModal({
    required this.preview,
    required this.onApplyFilter,
    required this.onApplySort,
  });

  @override
  ConsumerState<_SheetCopilotModal> createState() => _SheetCopilotModalState();
}

class _SheetCopilotModalState extends ConsumerState<_SheetCopilotModal> {
  final _cmdCtrl = TextEditingController();
  bool _running = false;
  bool _listening = false;
  String? _replyText;

  static const _suggestions = [
    'Total all amounts',
    'Add 18% GST column',
    'Clean duplicates',
    'Sort highest first',
    'Create pivot summary',
    'Show visual chart',
  ];

  @override
  void dispose() {
    _cmdCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleMic() async {
    final voice = ref.read(voiceEntryServiceProvider);
    if (_listening) {
      await voice.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() => _listening = true);
    final lang = ref.read(localeProvider).languageCode;
    await voice.startListening(
      localeId: VoiceEntryService.speechLocaleForApp(lang),
      onResult: (words, isFinal) {
        if (!mounted) return;
        setState(() {
          _cmdCtrl.text = words;
          if (isFinal) _listening = false;
        });
      },
      onError: (err) {
        if (!mounted) return;
        setState(() {
          _listening = false;
          _replyText = err;
        });
      },
    );
  }

  Future<void> _executeCommand([String? preset]) async {
    final text = (preset ?? _cmdCtrl.text).trim();
    if (text.isEmpty || _running) return;
    if (preset != null) _cmdCtrl.text = preset;

    setState(() {
      _running = true;
      _replyText = null;
    });

    try {
      final copilot = ref.read(sheetCopilotServiceProvider);
      final plan = await copilot.interpretCommand(
        command: text,
        preview: widget.preview,
      );
      final notifier = ref.read(workspaceProvider.notifier);

      switch (plan.action) {
        case CopilotActionType.addTotalRow:
          await notifier.applyFormulaTotalRow(
            numericColumnIndices: [plan.primaryColIndex],
            kind: plan.summaryKind,
          );
          break;
        case CopilotActionType.addGstColumn:
          await notifier.addCalculatedFormulaColumn(
            newColumnHeader: 'GST ${(plan.threshold ?? 18).toStringAsFixed(0)}%',
            operation: CalculatedColumnFormula.gstPercent,
            colAIndex: plan.primaryColIndex,
            taxPercent: plan.threshold ?? 18.0,
          );
          break;
        case CopilotActionType.addMultiplyColumn:
          await notifier.addCalculatedFormulaColumn(
            newColumnHeader: 'Calculated Total',
            operation: CalculatedColumnFormula.multiply,
            colAIndex: plan.primaryColIndex,
            colBIndex: plan.secondaryColIndex ?? plan.primaryColIndex,
          );
          break;
        case CopilotActionType.cleanDuplicates:
          await notifier.runMagicClean();
          break;
        case CopilotActionType.filterGreaterThan:
          final th = plan.threshold ?? 0;
          final matched = widget.preview.sampleRows.where((r) {
            final v = plan.primaryColIndex < r.length
                ? ExcelAutomationService.tryParseFlexibleNumber(r[plan.primaryColIndex])
                : null;
            return v != null && v > th;
          }).toList();
          if (mounted) {
            setState(() {
              _replyText =
                  '${plan.explanation} (${matched.length} matching rows found).';
            });
          }
          return;
        case CopilotActionType.filterLessThan:
          final th = plan.threshold ?? 0;
          final matched = widget.preview.sampleRows.where((r) {
            final v = plan.primaryColIndex < r.length
                ? ExcelAutomationService.tryParseFlexibleNumber(r[plan.primaryColIndex])
                : null;
            return v != null && v < th;
          }).toList();
          if (mounted) {
            setState(() {
              _replyText =
                  '${plan.explanation} (${matched.length} matching rows found).';
            });
          }
          return;
        case CopilotActionType.filterTextContains:
          widget.onApplyFilter(plan.queryText ?? '');
          if (mounted) Navigator.of(context).pop();
          return;
        case CopilotActionType.sortColumn:
          widget.onApplySort(plan.primaryColIndex, plan.sortAscending);
          if (mounted) Navigator.of(context).pop();
          return;
        case CopilotActionType.createPivot:
          final pivot = ref.read(excelAutomationServiceProvider).buildPivotSummary(
                widget.preview,
                groupColIndex: plan.primaryColIndex,
                valueColIndex: plan.secondaryColIndex ?? plan.primaryColIndex,
              );
          await notifier.savePivotSummaryTab(pivot);
          break;
        case CopilotActionType.openChart:
          if (mounted) {
            final nav = Navigator.of(context);
            nav.pop();
            await showExcelChartsSheet(
              nav.context,
              preview: widget.preview,
              initialCategoryCol: plan.primaryColIndex,
              initialValueCol: plan.secondaryColIndex,
            );
          }
          return;
        case CopilotActionType.answerSummary:
          break;
      }

      if (mounted) {
        setState(() {
          _replyText =
              '${plan.explanation}${plan.usedCloudAi ? " (Cloud AI)" : " (Offline Engine)"}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _replyText = 'Could not execute command: $e');
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Talk to Your Sheet (AI Copilot)',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Ask in plain English or Tamil — works 100% offline or enhanced with Cloud AI.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cmdCtrl,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _executeCommand(),
                  decoration: InputDecoration(
                    hintText: 'e.g. "Total Amount" or "Add 18% GST"',
                    prefixIcon: const Icon(Icons.chat_bubble_outline_rounded),
                    suffixIcon: IconButton(
                      tooltip: 'Speak command',
                      icon: Icon(
                        _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                        color: _listening ? scheme.error : scheme.primary,
                      ),
                      onPressed: _toggleMic,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _running ? null : () => _executeCommand(),
                child: _running
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Run'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _suggestions
                .map(
                  (s) => ActionChip(
                    label: Text(s, style: const TextStyle(fontSize: 12)),
                    onPressed: _running ? null : () => _executeCommand(s),
                  ),
                )
                .toList(),
          ),
          if (_replyText != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
              ),
              child: Text(
                _replyText!,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ],
        ],
      ),
      ),
    );
  }
}
