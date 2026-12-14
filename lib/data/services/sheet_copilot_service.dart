import 'dart:convert';

import 'ai_vision_ocr_service.dart';
import 'excel_automation_service.dart';
import 'excel_service.dart';

enum CopilotActionType {
  addTotalRow,
  addGstColumn,
  addMultiplyColumn,
  cleanDuplicates,
  filterGreaterThan,
  filterLessThan,
  filterTextContains,
  sortColumn,
  createPivot,
  openChart,
  answerSummary,
}

class CopilotActionPlan {
  final CopilotActionType action;
  final String explanation;
  final int primaryColIndex;
  final int? secondaryColIndex;
  final double? threshold;
  final String? queryText;
  final bool sortAscending;
  final FormulaSummaryKind summaryKind;
  final bool usedCloudAi;

  const CopilotActionPlan({
    required this.action,
    required this.explanation,
    this.primaryColIndex = 0,
    this.secondaryColIndex,
    this.threshold,
    this.queryText,
    this.sortAscending = false,
    this.summaryKind = FormulaSummaryKind.sum,
    this.usedCloudAi = false,
  });
}

/// "Talk to Your Sheet" AI Copilot: translates natural-language English/Tamil
/// commands into real spreadsheet actions (formulas, filters, pivots, charts,
/// Magic Clean) with 100% offline fallback + optional Cloud AI enhancement.
class SheetCopilotService {
  final AiVisionOcrService? _aiService;

  SheetCopilotService([this._aiService]);

  Future<CopilotActionPlan> interpretCommand({
    required String command,
    required ExcelWorkbookPreview preview,
  }) async {
    final clean = command.trim();
    if (clean.isEmpty) {
      return const CopilotActionPlan(
        action: CopilotActionType.answerSummary,
        explanation: 'Type or speak a command like "Total Amount", "Filter > 5000", "Sort by Amount", "Add GST 18%", or "Chart by Category".',
      );
    }

    // Try Cloud AI intent parsing first when configured & online, with instant deterministic fallback.
    if (_aiService != null && await _aiService.hasConfiguredApiKey()) {
      final aiPlan = await _tryCloudInterpret(clean, preview);
      if (aiPlan != null) return aiPlan;
    }

    return interpretOffline(command: clean, preview: preview);
  }

  Future<CopilotActionPlan?> _tryCloudInterpret(
    String command,
    ExcelWorkbookPreview preview,
  ) async {
    final headersIndexed = [
      for (var i = 0; i < preview.headers.length; i++) '$i: "${preview.headers[i]}"',
    ].join(', ');
    final prompt = '''
Map the user's spreadsheet command to ONE JSON action.
Sheet: "${preview.activeSheet}", Columns: [$headersIndexed]
User command: "$command"

Allowed actions:
- addTotalRow (summaryKind: sum|average|count|min|max, primaryColIndex)
- addGstColumn (primaryColIndex, threshold: taxPercent e.g. 18)
- addMultiplyColumn (primaryColIndex, secondaryColIndex)
- cleanDuplicates
- filterGreaterThan (primaryColIndex, threshold)
- filterLessThan (primaryColIndex, threshold)
- filterTextContains (queryText)
- sortColumn (primaryColIndex, sortAscending: true|false)
- createPivot (primaryColIndex: groupCol, secondaryColIndex: valueCol)
- openChart (primaryColIndex: categoryCol, secondaryColIndex: valueCol)
- answerSummary

Return ONLY JSON:
{"action":"...", "explanation":"...", "primaryColIndex":0, "secondaryColIndex":null, "threshold":null, "queryText":null, "sortAscending":false, "summaryKind":"sum"}
''';

    final raw = await _aiService?.runTextCopilotPrompt(prompt: prompt);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      var cleaned = raw.trim();
      final first = cleaned.indexOf('{');
      final last = cleaned.lastIndexOf('}');
      if (first >= 0 && last > first) {
        cleaned = cleaned.substring(first, last + 1);
      }
      final map = jsonDecode(cleaned) as Map<String, dynamic>;
      final actionName = map['action'] as String? ?? '';
      final action = CopilotActionType.values.firstWhere(
        (a) => a.name == actionName,
        orElse: () => CopilotActionType.answerSummary,
      );
      final maxCol = preview.headers.isEmpty ? 0 : preview.headers.length - 1;
      final pCol = ((map['primaryColIndex'] as num?)?.toInt() ?? 0).clamp(0, maxCol);
      final rawSec = (map['secondaryColIndex'] as num?)?.toInt();
      final sCol = rawSec?.clamp(0, maxCol);
      final kindName = map['summaryKind'] as String? ?? 'sum';
      final kind = FormulaSummaryKind.values.firstWhere(
        (k) => k.name == kindName,
        orElse: () => FormulaSummaryKind.sum,
      );
      return CopilotActionPlan(
        action: action,
        explanation: (map['explanation'] as String?) ?? 'Executed AI Copilot action.',
        primaryColIndex: pCol,
        secondaryColIndex: sCol,
        threshold: (map['threshold'] as num?)?.toDouble(),
        queryText: map['queryText'] as String?,
        sortAscending: map['sortAscending'] as bool? ?? false,
        summaryKind: kind,
        usedCloudAi: true,
      );
    } catch (_) {
      return null;
    }
  }

  static CopilotActionPlan interpretOffline({
    required String command,
    required ExcelWorkbookPreview preview,
  }) {
    final lower = command.toLowerCase();
    final headers = preview.headers;

    int findMatchingCol({bool preferNumeric = false, int fallback = 0}) {
      for (var i = 0; i < headers.length; i++) {
        final h = headers[i].trim().toLowerCase();
        if (h.isEmpty) continue;
        final words = h.split(RegExp(r'[\s/_-]+')).where((w) => w.length >= 2);
        if (words.any((w) => lower.contains(w))) {
          return i;
        }
      }
      if (preferNumeric) {
        final numericIdx = _firstNumericColumn(preview);
        if (numericIdx != null) return numericIdx;
      }
      return headers.isEmpty ? 0 : fallback.clamp(0, headers.length - 1);
    }

    final firstNum = _firstNumericColumn(preview) ??
        (headers.length > 1 ? headers.length - 1 : 0);
    final firstText = _firstTextColumn(preview);

    // 1. Chart request
    if (lower.contains('chart') ||
        lower.contains('graph') ||
        lower.contains('plot') ||
        lower.contains('visual') ||
        lower.contains('வரைபடம்')) {
      return CopilotActionPlan(
        action: CopilotActionType.openChart,
        explanation:
            'Opening visual chart for ${headers.isNotEmpty ? headers[firstNum] : "values"} by ${headers.isNotEmpty ? headers[firstText] : "category"}.',
        primaryColIndex: firstText,
        secondaryColIndex: firstNum,
      );
    }

    // 2. GST / Tax formula column
    if (lower.contains('gst') || lower.contains('tax')) {
      final pctMatch = RegExp(r'(\d+(?:\.\d+)?)\s*%?').firstMatch(lower);
      final tax = double.tryParse(pctMatch?.group(1) ?? '') ?? 18.0;
      final col = findMatchingCol(preferNumeric: true, fallback: firstNum);
      return CopilotActionPlan(
        action: CopilotActionType.addGstColumn,
        explanation: 'Adding ${tax.toStringAsFixed(0)}% GST formula column on ${headers.elementAtOrNull(col) ?? "Amount"}.',
        primaryColIndex: col,
        threshold: tax,
      );
    }

    // 3. Multiply / Qty * Price
    if (lower.contains('multiply') ||
        (lower.contains('qty') && lower.contains('price')) ||
        lower.contains('product')) {
      final numCols = _allNumericColumns(preview);
      final colA = numCols.isNotEmpty ? numCols.first : 0;
      final colB = numCols.length > 1 ? numCols[1] : firstNum;
      return CopilotActionPlan(
        action: CopilotActionType.addMultiplyColumn,
        explanation: 'Adding calculated column (${headers.elementAtOrNull(colA) ?? "A"} × ${headers.elementAtOrNull(colB) ?? "B"}).',
        primaryColIndex: colA,
        secondaryColIndex: colB,
      );
    }

    // 4. Pivot / Group by
    if (lower.contains('pivot') ||
        lower.contains('group by') ||
        lower.contains('by vendor') ||
        lower.contains('by category') ||
        lower.contains('by item')) {
      final groupCol = findMatchingCol(preferNumeric: false, fallback: firstText);
      return CopilotActionPlan(
        action: CopilotActionType.createPivot,
        explanation:
            'Building Pivot Summary grouped by ${headers.elementAtOrNull(groupCol) ?? "Category"}.',
        primaryColIndex: groupCol,
        secondaryColIndex: firstNum,
      );
    }

    // 5. Magic Clean / Duplicates
    if (lower.contains('clean') ||
        lower.contains('duplicate') ||
        lower.contains('dedup') ||
        lower.contains('trim')) {
      return const CopilotActionPlan(
        action: CopilotActionType.cleanDuplicates,
        explanation: 'Running Magic Clean to remove duplicates, fix dates, and clean currency.',
      );
    }

    // 6. Numeric filter (> or above or over / < or below or under)
    final numThresholdMatch =
        RegExp(r'(?:above|over|greater than|more than|>|>=)\s*(\d+(?:\.\d+)?)')
            .firstMatch(lower);
    if (numThresholdMatch != null) {
      final val = double.parse(numThresholdMatch.group(1)!);
      final col = findMatchingCol(preferNumeric: true, fallback: firstNum);
      return CopilotActionPlan(
        action: CopilotActionType.filterGreaterThan,
        explanation:
            'Filtering rows where ${headers.elementAtOrNull(col) ?? "value"} > $val.',
        primaryColIndex: col,
        threshold: val,
      );
    }

    final lessMatch =
        RegExp(r'(?:below|under|less than|<|<=)\s*(\d+(?:\.\d+)?)')
            .firstMatch(lower);
    if (lessMatch != null) {
      final val = double.parse(lessMatch.group(1)!);
      final col = findMatchingCol(preferNumeric: true, fallback: firstNum);
      return CopilotActionPlan(
        action: CopilotActionType.filterLessThan,
        explanation:
            'Filtering rows where ${headers.elementAtOrNull(col) ?? "value"} < $val.',
        primaryColIndex: col,
        threshold: val,
      );
    }

    // 7. Sort
    if (lower.contains('sort') || lower.contains('order') || lower.contains('highest') || lower.contains('lowest')) {
      final asc = lower.contains('asc') ||
          lower.contains('lowest') ||
          lower.contains('a-z') ||
          lower.contains('small');
      final col = findMatchingCol(preferNumeric: true, fallback: firstNum);
      return CopilotActionPlan(
        action: CopilotActionType.sortColumn,
        explanation:
            'Sorting by ${headers.elementAtOrNull(col) ?? "column"} (${asc ? "A → Z / Low → High" : "High → Low"}).',
        primaryColIndex: col,
        sortAscending: asc,
      );
    }

    // 8. Total / Sum / Average / Count / Min / Max
    if (lower.contains('total') ||
        lower.contains('sum') ||
        lower.contains('average') ||
        lower.contains('avg') ||
        lower.contains('count') ||
        lower.contains('min') ||
        lower.contains('max') ||
        lower.contains('மொத்தம்')) {
      final kind = lower.contains('avg') || lower.contains('average')
          ? FormulaSummaryKind.average
          : lower.contains('count')
              ? FormulaSummaryKind.count
              : lower.contains('min')
                  ? FormulaSummaryKind.min
                  : lower.contains('max')
                      ? FormulaSummaryKind.max
                      : FormulaSummaryKind.sum;
      final col = findMatchingCol(preferNumeric: true, fallback: firstNum);
      return CopilotActionPlan(
        action: CopilotActionType.addTotalRow,
        explanation:
            'Adding =${kind.excelFunction}(...) formula row for ${headers.elementAtOrNull(col) ?? "numeric columns"}.',
        primaryColIndex: col,
        summaryKind: kind,
      );
    }

    // 9. Text filter ("show X" / "find X")
    final showMatch = RegExp(r'^(?:show|find|filter|search)\s+(.+)$').firstMatch(lower);
    if (showMatch != null) {
      final term = showMatch.group(1)!.trim();
      return CopilotActionPlan(
        action: CopilotActionType.filterTextContains,
        explanation: 'Filtering sheet rows containing "$term".',
        queryText: term,
      );
    }

    // 10. Quick summary answer
    final summaries =
        ExcelAutomationService(ExcelService()).computeColumnSummaries(preview);
    if (summaries.isNotEmpty) {
      final s = summaries.first;
      return CopilotActionPlan(
        action: CopilotActionType.answerSummary,
        explanation:
            '${preview.totalDataRows} rows • ${s.header}: Total ${ExcelAutomationService.formatCompactNumber(s.sum)}, Avg ${ExcelAutomationService.formatCompactNumber(s.average)} (Min ${ExcelAutomationService.formatCompactNumber(s.min)} / Max ${ExcelAutomationService.formatCompactNumber(s.max)}).',
      );
    }
    return CopilotActionPlan(
      action: CopilotActionType.answerSummary,
      explanation:
          'Active sheet "${preview.activeSheet}" has ${preview.totalDataRows} rows and ${headers.length} columns.',
    );
  }

  static List<int> _allNumericColumns(ExcelWorkbookPreview preview) {
    final result = <int>[];
    for (var c = 0; c < preview.headers.length; c++) {
      var hits = 0;
      for (final row in preview.sampleRows.take(25)) {
        if (c < row.length &&
            ExcelAutomationService.tryParseFlexibleNumber(row[c]) != null) {
          hits++;
        }
      }
      if (hits > 0) result.add(c);
    }
    return result;
  }

  static int? _firstNumericColumn(ExcelWorkbookPreview preview) {
    final all = _allNumericColumns(preview);
    return all.isNotEmpty ? all.last : null;
  }

  static int _firstTextColumn(ExcelWorkbookPreview preview) {
    final numeric = _allNumericColumns(preview).toSet();
    for (var c = 0; c < preview.headers.length; c++) {
      if (!numeric.contains(c)) return c;
    }
    return 0;
  }
}
