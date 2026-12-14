import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_automation_service.dart';
import '../../data/services/excel_service.dart';

enum ChartDisplayKind { bar, line, pie }

Future<void> showExcelChartsSheet(
  BuildContext context, {
  required ExcelWorkbookPreview preview,
  int? initialCategoryCol,
  int? initialValueCol,
}) {
  return showMobileBottomSheet<void>(
    context: context,
    builder: (_) => _ExcelChartsSheet(
      preview: preview,
      initialCategoryCol: initialCategoryCol,
      initialValueCol: initialValueCol,
    ),
  );
}

class _ChartBucket {
  final String label;
  final double value;
  const _ChartBucket(this.label, this.value);
}

class _ExcelChartsSheet extends StatefulWidget {
  final ExcelWorkbookPreview preview;
  final int? initialCategoryCol;
  final int? initialValueCol;

  const _ExcelChartsSheet({
    required this.preview,
    this.initialCategoryCol,
    this.initialValueCol,
  });

  @override
  State<_ExcelChartsSheet> createState() => _ExcelChartsSheetState();
}

class _ExcelChartsSheetState extends State<_ExcelChartsSheet> {
  ChartDisplayKind _kind = ChartDisplayKind.bar;
  late int _catCol;
  late int _valCol;

  @override
  void initState() {
    super.initState();
    final colCount = widget.preview.headers.length;
    final summaries = ExcelAutomationService(ExcelService())
        .computeColumnSummaries(widget.preview);
    _valCol = (widget.initialValueCol ??
            (summaries.isNotEmpty
                ? summaries.last.colIndex
                : (colCount > 1 ? colCount - 1 : 0)))
        .clamp(0, math.max(0, colCount - 1));
    _catCol = (widget.initialCategoryCol ?? (_valCol == 0 && colCount > 1 ? 1 : 0))
        .clamp(0, math.max(0, colCount - 1));
  }

  List<_ChartBucket> _buildBuckets() {
    final grouped = <String, double>{};
    for (final row in widget.preview.sampleRows) {
      final rawCat = _catCol < row.length ? row[_catCol].trim() : '';
      final cat = rawCat.isEmpty ? 'Other' : rawCat;
      final upper = cat.toUpperCase();
      if (upper == 'SUM' || upper == 'TOTAL' || upper == 'GRAND TOTAL') continue;
      final rawVal = _valCol < row.length ? row[_valCol] : '';
      final numVal = ExcelAutomationService.tryParseFlexibleNumber(rawVal);
      if (numVal == null) continue;
      grouped[cat] = (grouped[cat] ?? 0) + numVal;
    }
    final list = grouped.entries.map((e) => _ChartBucket(e.key, e.value)).toList();
    if (_kind != ChartDisplayKind.line) {
      list.sort((a, b) => b.value.compareTo(a.value));
    }
    return list.take(10).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final headers = widget.preview.headers;
    final buckets = _buildBuckets();
    final total = buckets.fold<double>(0, (p, b) => p + b.value);
    final avg = buckets.isEmpty ? 0.0 : total / buckets.length;
    final maxVal = buckets.fold<double>(0, (p, b) => math.max(p, b.value));

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.bar_chart_rounded, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Visual Sheet Charts',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Text(
                  widget.preview.activeSheet,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<ChartDisplayKind>(
              segments: const [
                ButtonSegment(
                  value: ChartDisplayKind.bar,
                  icon: Icon(Icons.bar_chart_rounded, size: 18),
                  label: Text('Bar'),
                ),
                ButtonSegment(
                  value: ChartDisplayKind.line,
                  icon: Icon(Icons.show_chart_rounded, size: 18),
                  label: Text('Line'),
                ),
                ButtonSegment(
                  value: ChartDisplayKind.pie,
                  icon: Icon(Icons.pie_chart_rounded, size: 18),
                  label: Text('Pie'),
                ),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 12),
            if (headers.isNotEmpty)
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _catCol,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Category (X)',
                        isDense: true,
                      ),
                      items: [
                        for (var i = 0; i < headers.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text(
                              headers[i].isEmpty ? 'Col ${i + 1}' : headers[i],
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _catCol = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _valCol,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Numeric Value (Y)',
                        isDense: true,
                      ),
                      items: [
                        for (var i = 0; i < headers.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text(
                              headers[i].isEmpty ? 'Col ${i + 1}' : headers[i],
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _valCol = v);
                      },
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 14),
            if (buckets.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Text(
                  'No numeric values found in the selected value column. Pick another numeric column above.',
                  textAlign: TextAlign.center,
                ),
              )
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _KpiChip(
                    label: 'Total',
                    value: ExcelAutomationService.formatCompactNumber(total),
                    color: scheme.primary,
                  ),
                  _KpiChip(
                    label: 'Average',
                    value: ExcelAutomationService.formatCompactNumber(avg),
                    color: scheme.secondary,
                  ),
                  _KpiChip(
                    label: 'Peak',
                    value: ExcelAutomationService.formatCompactNumber(maxVal),
                    color: AppTheme.warning,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                height: 240,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: CustomPaint(
                  size: const Size(double.infinity, 216),
                  painter: _SheetChartPainter(
                    kind: _kind,
                    buckets: buckets,
                    primaryColor: scheme.primary,
                    secondaryColor: scheme.secondary,
                    labelColor: scheme.onSurface.withValues(alpha: 0.78),
                    gridColor: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ...List.generate(buckets.length, (i) {
                final b = buckets[i];
                final pct = total > 0 ? (b.value / total * 100) : 0.0;
                final c = _paletteColor(i, scheme.primary);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          b.label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${ExcelAutomationService.formatCompactNumber(b.value)} (${pct.toStringAsFixed(1)}%)',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  static Color _paletteColor(int index, Color primary) {
    final palette = [
      primary,
      const Color(0xFF10B981),
      const Color(0xFFF59E0B),
      const Color(0xFF6366F1),
      const Color(0xFFEC4899),
      const Color(0xFF0EA5E9),
      const Color(0xFF8B5CF6),
      const Color(0xFF14B8A6),
      const Color(0xFFEF4444),
      const Color(0xFF64748B),
    ];
    return palette[index % palette.length];
  }
}

class _KpiChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _KpiChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
          ),
          Text(
            value,
            style: TextStyle(fontSize: 15, color: color, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _SheetChartPainter extends CustomPainter {
  final ChartDisplayKind kind;
  final List<_ChartBucket> buckets;
  final Color primaryColor;
  final Color secondaryColor;
  final Color labelColor;
  final Color gridColor;

  _SheetChartPainter({
    required this.kind,
    required this.buckets,
    required this.primaryColor,
    required this.secondaryColor,
    required this.labelColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (buckets.isEmpty) return;
    final maxVal = buckets.fold<double>(1.0, (p, b) => math.max(p, b.value));
    final total = buckets.fold<double>(0.0, (p, b) => p + math.max(0, b.value));

    if (kind == ChartDisplayKind.pie) {
      final center = Offset(size.width / 2, size.height / 2);
      final radius = math.min(size.width, size.height) * 0.42;
      final rect = Rect.fromCircle(center: center, radius: radius);
      var startAngle = -math.pi / 2;
      for (var i = 0; i < buckets.length; i++) {
        final v = math.max(0.0, buckets[i].value);
        final sweep = total > 0 ? (v / total) * math.pi * 2 : 0.0;
        final paint = Paint()
          ..color = _ExcelChartsSheetState._paletteColor(i, primaryColor)
          ..style = PaintingStyle.fill;
        canvas.drawArc(rect, startAngle, sweep, true, paint);
        startAngle += sweep;
      }
      // Donut hole
      canvas.drawCircle(
        center,
        radius * 0.46,
        Paint()..color = gridColor.withValues(alpha: 0.14),
      );
      return;
    }

    const leftPad = 10.0;
    const bottomPad = 24.0;
    const topPad = 10.0;
    final chartW = size.width - leftPad * 2;
    final chartH = size.height - bottomPad - topPad;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = topPad + (chartH / 3) * i;
      canvas.drawLine(Offset(leftPad, y), Offset(size.width - leftPad, y), gridPaint);
    }

    if (kind == ChartDisplayKind.bar) {
      final slotW = chartW / buckets.length;
      final barW = math.min(34.0, slotW * 0.58);
      for (var i = 0; i < buckets.length; i++) {
        final b = buckets[i];
        final frac = (b.value / maxVal).clamp(0.0, 1.0);
        final h = math.max(4.0, chartH * frac);
        final x = leftPad + i * slotW + (slotW - barW) / 2;
        final y = topPad + chartH - h;
        final rrect = RRect.fromRectAndCorners(
          Rect.fromLTWH(x, y, barW, h),
          topLeft: const Radius.circular(6),
          topRight: const Radius.circular(6),
        );
        canvas.drawRRect(
          rrect,
          Paint()..color = _ExcelChartsSheetState._paletteColor(i, primaryColor),
        );
        _drawLabel(
          canvas,
          b.label.length > 7 ? '${b.label.substring(0, 6)}…' : b.label,
          Offset(leftPad + i * slotW + slotW / 2, topPad + chartH + 4),
        );
      }
      return;
    }

    // Line chart
    final path = Path();
    final points = <Offset>[];
    final stepX = buckets.length > 1 ? chartW / (buckets.length - 1) : chartW / 2;
    for (var i = 0; i < buckets.length; i++) {
      final frac = (buckets[i].value / maxVal).clamp(0.0, 1.0);
      final x = buckets.length > 1 ? leftPad + i * stepX : leftPad + chartW / 2;
      final y = topPad + chartH * (1 - frac);
      final pt = Offset(x, y);
      points.add(pt);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = primaryColor
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke,
    );
    for (var i = 0; i < points.length; i++) {
      canvas.drawCircle(points[i], 5, Paint()..color = secondaryColor);
      _drawLabel(
        canvas,
        buckets[i].label.length > 6
            ? '${buckets[i].label.substring(0, 5)}…'
            : buckets[i].label,
        Offset(points[i].dx, topPad + chartH + 4),
      );
    }
  }

  void _drawLabel(Canvas canvas, String text, Offset centerTop) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 10, color: labelColor),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 64);
    tp.paint(canvas, Offset(centerTop.dx - tp.width / 2, centerTop.dy));
  }

  @override
  bool shouldRepaint(covariant _SheetChartPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.buckets != buckets ||
      oldDelegate.primaryColor != primaryColor;
}
