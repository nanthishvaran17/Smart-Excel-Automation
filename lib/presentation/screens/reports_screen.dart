import 'dart:io';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/user.dart';
import '../../domain/services/future_hooks.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import 'ai_assistant_sheet.dart';

class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final ws = ref.watch(workspaceProvider);
    final auth = ref.watch(authProvider);
    final role = auth.user?.role ?? Role.staff;
    final perms = role.permissions;
    final resultEngine = ref.watch(resultEngineProvider);
    final session = ws.activeSession;
    final subject = ws.subjects.isNotEmpty ? ws.subjects.first : null;

    final analytics = resultEngine.computeClassAnalytics(
      results: ws.activeSessionResults,
      maxMarks: subject?.maxMarks ?? 100,
      passMarks: subject?.passMarks ?? 40,
    );

    // Compute SGPA/CGPA & arrear detection across active students
    final markByReg = {
      for (final r in ws.activeSessionResults) r.registerNumber: r.numericMark,
    };
    final absentRegs = {
      for (final r in ws.activeSessionResults)
        if (r.confirmedValue.toUpperCase() == 'AB') r.registerNumber,
    };

    final studentSummaries = ws.students.map((st) {
      final rawMap = <String, double?>{};
      final absentSet = <String>{};
      for (final sub in ws.subjects) {
        if (sub.id == (session?.subjectId ?? 'SUB-CS301')) {
          rawMap[sub.id] = markByReg[st.registerNumber] ?? 68;
          if (absentRegs.contains(st.registerNumber)) {
            absentSet.add(sub.id);
          }
        } else {
          rawMap[sub.id] = 74;
        }
      }
      return resultEngine.computeStudentResult(
        student: st,
        subjects: ws.subjects,
        rawMarksBySubjectId: rawMap,
        absentSubjectIds: absentSet,
        graceRule: ws.graceRule,
      );
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.t('reports_title')),
        actions: [
          FilledButton.tonalIcon(
            onPressed: () {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => const AiAssistantSheet(),
              );
            },
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: const Text('Ask AI'),
          ),
          const SizedBox(width: AppTheme.s8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          // Top Summary KPI Grid
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: AppTheme.s8,
            crossAxisSpacing: AppTheme.s8,
            childAspectRatio: 1.85,
            children: [
              _KpiCard(
                label: 'Class Average',
                value: analytics.classAverage.toStringAsFixed(1),
                color: AppTheme.primary,
                icon: Icons.analytics_outlined,
              ),
              _KpiCard(
                label: 'Topper (${analytics.topperRegisterNumber})',
                value: analytics.highestMark.toStringAsFixed(0),
                color: AppTheme.accent,
                icon: Icons.emoji_events_outlined,
              ),
              _KpiCard(
                label: 'Pass / Fail',
                value: '${analytics.passCount} / ${analytics.failCount}',
                color: const Color(0xFF7C3AED),
                icon: Icons.pie_chart_outline_rounded,
              ),
              _KpiCard(
                label: 'Absentees',
                value: '${analytics.absentCount}',
                color: AppTheme.warning,
                icon: Icons.person_off_outlined,
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s16),

          // Score Distribution Bar Chart (fl_chart)
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Mark Distribution',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppTheme.s16),
                SizedBox(
                  height: 180,
                  child: BarChart(
                    BarChartData(
                      gridData: const FlGridData(show: false),
                      borderData: FlBorderData(show: false),
                      titlesData: FlTitlesData(
                        leftTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            getTitlesWidget: (val, _) {
                              const labels = [
                                '0-20',
                                '21-40',
                                '41-60',
                                '61-80',
                                '81-100',
                              ];
                              final idx = val.toInt();
                              return Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  idx >= 0 && idx < labels.length
                                      ? labels[idx]
                                      : '',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      barGroups: List.generate(5, (i) {
                        return BarChartGroupData(
                          x: i,
                          barRods: [
                            BarChartRodData(
                              toY: analytics.scoreBuckets[i].toDouble(),
                              width: 24,
                              borderRadius: BorderRadius.circular(6),
                              color: i <= 1 ? AppTheme.danger : AppTheme.primary,
                            ),
                          ],
                        );
                      }),
                    ),
                  ),
                ),
                const SizedBox(height: AppTheme.s8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: analytics.gradeDistribution.entries
                      .map(
                        (e) => StatusPill(
                          label: '${e.key}: ${e.value}',
                          color: e.key == 'RA'
                              ? AppTheme.danger
                              : AppTheme.primary,
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),

          // Export & HOD Direct Actions (Role-checked)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: session == null
                    ? null
                    : () {
                        if (!perms.canExportOfficialPdf) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Restricted: Official Result PDF requires HOD or Exam Cell role.',
                              ),
                            ),
                          );
                          return;
                        }
                        _generateAndPreviewPdf(context, ref, analytics);
                      },
                icon: Icon(
                  perms.canExportOfficialPdf
                      ? Icons.picture_as_pdf_rounded
                      : Icons.lock_outline_rounded,
                ),
                label: Text(l10n.t('export_pdf')),
              ),
              OutlinedButton.icon(
                onPressed: session == null
                    ? null
                    : () => _exportCsv(context, ref),
                icon: const Icon(Icons.table_rows_outlined),
                label: Text(l10n.t('export_csv')),
              ),
              OutlinedButton.icon(
                onPressed: session == null
                    ? null
                    : () async {
                        final file = File(session.excelFilePath);
                        if (!await file.exists()) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Workbook file not found on disk yet. Confirm a scan or pick an .xlsx file first.',
                                ),
                              ),
                            );
                          }
                          return;
                        }
                        await SharePlus.instance.share(
                          ShareParams(
                            files: [XFile(session.excelFilePath)],
                            text: '${session.title} Excel Sheet',
                          ),
                        );
                      },
                icon: const Icon(Icons.share_outlined),
                label: Text(l10n.t('export_excel')),
              ),
              FilledButton.tonalIcon(
                onPressed: () async {
                  await ref.read(workspaceProvider.notifier).notifyHodNow();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('HOD & Exam Cell notified with latest sheet!'),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.send_rounded),
                label: Text(l10n.t('notify_hod')),
              ),
              FilledButton.tonalIcon(
                onPressed: () async {
                  if (!perms.canApproveResults) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Restricted: Approving & locking results requires HOD or Exam Cell role.',
                        ),
                      ),
                    );
                    return;
                  }
                  await ref
                      .read(workspaceProvider.notifier)
                      .updateActiveSheetAccessMode(
                        mode: SheetAccessMode.viewOnly,
                      );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: AppTheme.accent,
                        content: Text(
                          'Results approved & workbook locked as View Only.',
                        ),
                      ),
                    );
                  }
                },
                icon: Icon(
                  perms.canApproveResults
                      ? Icons.verified_rounded
                      : Icons.lock_outline_rounded,
                ),
                label: const Text('Approve & Lock'),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s24),

          // Cohort Performance & Arrear-Risk Predictor (Future Scope Hook active offline)
          FutureBuilder<List<PerformancePrediction>>(
            future: HeuristicPerformancePredictor().predictCohortRisk(
              historicalSummaries: studentSummaries,
            ),
            builder: (context, snap) {
              final preds = snap.data ?? const <PerformancePrediction>[];
              if (preds.isEmpty) return const SizedBox.shrink();
              final highRisk =
                  preds.where((p) => p.riskBand == 'High Arrear Risk').toList();
              final moderate =
                  preds.where((p) => p.riskBand == 'Moderate Risk').toList();
              return Padding(
                padding: const EdgeInsets.only(bottom: AppTheme.s16),
                child: SmartCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.insights_rounded,
                            color: AppTheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Cohort Arrear-Risk Predictor',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          StatusPill(
                            label: '${highRisk.length} High Risk',
                            color: highRisk.isEmpty
                                ? AppTheme.accent
                                : AppTheme.danger,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'High Risk: ${highRisk.length} • Moderate: ${moderate.length} • On Track: ${preds.length - highRisk.length - moderate.length}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (highRisk.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        ...highRisk.take(3).map(
                              (p) => Text(
                                '• ${p.registerNumber}: ${p.recommendation}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.danger,
                                ),
                              ),
                            ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),

          // SGPA / CGPA / Grace & Arrear Detection Table
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'SGPA, CGPA & Arrear Tracker',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              TextButton.icon(
                onPressed: () {
                  if (!perms.canPerformRevaluation) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Restricted: Revaluation requires HOD or Exam Cell role.',
                        ),
                      ),
                    );
                    return;
                  }
                  _showRevaluationDialog(context, ref);
                },
                icon: Icon(
                  perms.canPerformRevaluation
                      ? Icons.rate_review_outlined
                      : Icons.lock_outline_rounded,
                  size: 18,
                ),
                label: const Text('+ Revaluation'),
              ),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          ...studentSummaries.map(
            (st) => Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s8),
              child: SmartCard(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${st.registerNumber} • ${st.studentName}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            st.hasArrears
                                ? 'Arrears: ${st.arrearSubjects.join(', ')}'
                                : 'All Clear • Grace applied where eligible',
                            style: TextStyle(
                              fontSize: 12,
                              color: st.hasArrears
                                  ? AppTheme.danger
                                  : AppTheme.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'SGPA ${st.sgpa.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          'CGPA ${st.cgpa.toStringAsFixed(2)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Revaluation Records Side-by-Side
          if (ws.revaluations.isNotEmpty) ...[
            const SizedBox(height: AppTheme.s16),
            Text(
              'Revaluation Side-by-Side',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppTheme.s8),
            ...ws.revaluations.map(
              (rev) => Padding(
                padding: const EdgeInsets.only(bottom: AppTheme.s8),
                child: SmartCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${rev.registerNumber} • ${rev.subjectCode}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              'Reason: ${rev.reason}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '${rev.oldMark.toStringAsFixed(0)} → ${rev.newMark.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: AppTheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _generateAndPreviewPdf(
    BuildContext context,
    WidgetRef ref,
    ClassAnalytics analytics,
  ) async {
    final ws = ref.read(workspaceProvider);
    final inst = ref.read(institutionProvider);
    final pdfSvc = ref.read(pdfReportServiceProvider);

    final bytes = await pdfSvc.buildResultSheetPdf(
      institution: inst,
      session: ws.activeSession!,
      results: ws.activeSessionResults,
      analytics: analytics,
    );
    await pdfSvc.savePdfToExports(
      pdfBytes: bytes,
      filePrefix: ws.activeSession!.subjectId,
    );
    await pdfSvc.previewOrPrintPdf(bytes, ws.activeSession!.title);
  }

  Future<void> _exportCsv(BuildContext context, WidgetRef ref) async {
    final ws = ref.read(workspaceProvider);
    final path = await ref.read(excelServiceProvider).exportResultsToCsv(
          sessionTitle: ws.activeSession!.title,
          results: ws.activeSessionResults,
        );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('CSV exported to $path')),
    );
  }

  Future<void> _showRevaluationDialog(BuildContext context, WidgetRef ref) async {
    final regCtrl = TextEditingController(text: '24CS003');
    final oldCtrl = TextEditingController(text: '37');
    final newCtrl = TextEditingController(text: '44');
    final reasonCtrl = TextEditingController(text: 'Q3b totaling correction');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record Revaluation'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: regCtrl,
              decoration: const InputDecoration(labelText: 'Register No'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: oldCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Old Mark'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: newCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'New Mark'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok == true) {
      final ws = ref.read(workspaceProvider);
      final reg = regCtrl.text.trim().toUpperCase();
      final matchedStudent = ws.students
          .where((s) => s.registerNumber.toUpperCase() == reg)
          .firstOrNull;
      final activeSub = ws.subjects
          .where((s) => s.id == ws.activeSession?.subjectId)
          .firstOrNull;
      await ref.read(workspaceProvider.notifier).addRevaluation(
            registerNumber: reg,
            studentName: matchedStudent?.name ?? 'Student $reg',
            subjectCode: activeSub?.code ?? 'CS301',
            subjectName: activeSub?.name ??
                ws.activeSession?.subjectName ??
                'Data Structures & Algorithms',
            oldMark: double.tryParse(oldCtrl.text) ?? 0,
            newMark: double.tryParse(newCtrl.text) ?? 0,
            reason: reasonCtrl.text.trim(),
          );
    }
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;

  const _KpiCard({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return SmartCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  value,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
