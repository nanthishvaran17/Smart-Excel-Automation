import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart' hide BorderStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/core/theme/app_theme.dart';
import 'package:smart_mark_scan/data/services/excel_automation_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/ocr_service.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/domain/entities/sheet_share_link.dart';
import 'package:smart_mark_scan/domain/services/validation_engine.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/screens/setup_screen.dart';
import 'package:smart_mark_scan/presentation/widgets/excel_power_sheets.dart';
import 'package:smart_mark_scan/presentation/widgets/excel_preview_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
      });

  test('#1 Auto-Formula summary stats, Total Row & Calculated Column write real Excel formulas',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_formula_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final path = await excelSvc.createNewWorkbook(
      title: 'Sales',
      sheetName: 'Sales',
      headers: ['Item', 'Qty', 'Price'],
      initialRows: [
        ['Pen', '10', '20'],
        ['Book', '5', '100'],
      ],
    );

    final preview = await excelSvc.inspectWorkbook(path);
    final stats = autoSvc.computeColumnSummaries(preview);
    expect(stats[1].sum, 15);
    expect(stats[2].sum, 120);
    expect(stats[2].average, 60);

    final withCalc = await autoSvc.addCalculatedFormulaColumn(
      filePath: path,
      sheetName: 'Sales',
      newColumnHeader: 'Amount',
      operation: CalculatedColumnFormula.multiply,
      colAIndex: 1,
      colBIndex: 2,
    );
    expect(withCalc.headers, contains('Amount'));
    expect(withCalc.sampleRows[0][3], '=B2*C2');

    final withTotal = await autoSvc.addFormulaTotalRow(
      filePath: path,
      sheetName: 'Sales',
      numericColumnIndices: [1, 2, 3],
      kind: FormulaSummaryKind.sum,
    );
    expect(withTotal.sampleRows.last[0], 'SUM');
    expect(withTotal.sampleRows.last[1], '=SUM(B2:B3)');
    expect(withTotal.sampleRows.last[3], '=SUM(D2:D3)');
  });

  test('#2 Magic Clean deduplicates rows, cleans currency, normalizes dates & splits columns',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_clean_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final path = await excelSvc.createNewWorkbook(
      title: 'Dirty',
      sheetName: 'Data',
      headers: ['Party', 'Date', 'Amount'],
      initialRows: [
        ['  ramesh - 9876543210  ', '13/12/2026', '₹ 1,250'],
        ['ramesh - 9876543210', '13-12-2026', '₹ 1,250'],
        ['  suresh - 9000011111 ', '01/02/2026', '₹ 500'],
      ],
    );

    final res = await autoSvc.cleanAndDeduplicateSheet(
      filePath: path,
      sheetName: 'Data',
      removeDuplicates: true,
      trimWhitespace: true,
      caseMode: CleanTextCase.titleCase,
      normalizeDatesIso: true,
      stripCurrencyFromNumbers: true,
      splitColumnIndex: 0,
      splitDelimiter: '-',
    );

    expect(res.duplicatesRemoved, 1);
    expect(res.datesNormalized, greaterThanOrEqualTo(2));
    expect(res.numbersCleaned, greaterThanOrEqualTo(2));
    expect(res.splitApplied, isTrue);
    expect(res.preview.totalDataRows, 2);
    expect(res.preview.sampleRows[0][0], 'Ramesh');
    expect(res.preview.sampleRows[0][1], '9876543210');
    expect(res.preview.sampleRows[0][2], '2026-12-13');
    expect(res.preview.sampleRows[0][3], '1250');
  });

  test('#3 OcrService extracts multi-item Invoice/Receipt headers & line items',
      () {
    final ocr = OcrService(ValidationEngine());
    const rawBill = '''
Sri Murugan Super Mart
Invoice No: INV-2045
Date: 13/12/2026
GSTIN: 33AABCU9603R1ZM
Sugar 2 x 50 100.00
Filter Coffee 1 240.00 240.00
Milk Packet 64.00
CGST 18.00
Grand Total 422.00
''';

    final res = ocr.extractStructuredReceiptOrCard(rawBill);
    expect(res.vendorName, 'Sri Murugan Super Mart');
    expect(res.invoiceNumber, 'INV-2045');
    expect(res.date, '13/12/2026');
    expect(res.gstin, '33AABCU9603R1ZM');
    expect(res.grandTotal, '422.00');
    expect(res.items.length, 3);
    expect(res.items[0].itemName, 'Sugar');
    expect(res.items[0].qty, '2');
    expect(res.items[0].amount, '100.00');
    expect(res.toLineItemRows().length, 3);
  });

  test('#4 Compare & VLOOKUP fills missing column values from secondary workbook',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_vlookup_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final masterPath = await excelSvc.createNewWorkbook(
      title: 'Invoices',
      sheetName: 'Invoices',
      headers: ['InvNo', 'Customer'],
      initialRows: [
        ['INV-1', 'Arun'],
        ['INV-2', 'Bala'],
        ['INV-3', 'Chitra'],
      ],
    );
    final bankPath = await excelSvc.createNewWorkbook(
      title: 'Bank',
      sheetName: 'Bank',
      headers: ['RefNo', 'Status'],
      initialRows: [
        ['INV-1', 'Paid'],
        ['INV-3', 'Paid'],
        ['INV-9', 'Paid'],
      ],
    );

    final diff = await autoSvc.compareWorkbooks(
      primaryPath: masterPath,
      primaryKeyCol: 0,
      secondaryPath: bankPath,
      secondaryKeyCol: 0,
    );
    expect(diff.matchedCount, 2);
    expect(diff.onlyInPrimary.length, 1);
    expect(diff.onlyInSecondary.length, 1);

    final filled = await autoSvc.applyLookupFillToPrimary(
      primaryPath: masterPath,
      primarySheet: 'Invoices',
      primaryKeyCol: 0,
      secondaryPath: bankPath,
      secondaryKeyCol: 0,
      secondarySourceCol: 1,
      targetHeaderName: 'Payment Status',
    );
    expect(filled.updatedRows, 2);
    expect(filled.preview.headers, ['InvNo', 'Customer', 'Payment Status']);
    expect(filled.preview.sampleRows[0][2], 'Paid');
    expect(filled.preview.sampleRows[1][2], '');
    expect(filled.preview.sampleRows[2][2], 'Paid');
  });

  test('#5 Universal real-life Excel templates initialize clean workbooks',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_tpl_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    expect(ExcelTemplatePreset.presets.length, 6);

    for (final preset in ExcelTemplatePreset.presets) {
      final path = await excelSvc.createNewWorkbook(
        title: preset.defaultFileName,
        sheetName: preset.defaultTabName,
        headers: preset.headers,
      );
      final preview = await excelSvc.inspectWorkbook(path);
      expect(preview.activeSheet, preset.defaultTabName);
      expect(preview.headers, preset.headers);
    }
  });

  test('#6 Conditional Audit highlights issues & Bulk Column Transform fills/replaces',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_audit_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final path = await excelSvc.createNewWorkbook(
      title: 'AuditTest',
      sheetName: 'Sheet1',
      headers: ['SNo', 'ID', 'Amount', 'Status'],
      initialRows: [
        ['', 'A1', '200', ''],
        ['', 'A1', '-50', 'Unpaid'],
        ['', 'A2', '1500', 'Unpaid'],
      ],
    );

    final preview = await excelSvc.inspectWorkbook(path);
    final audit = autoSvc.auditSheetCells(
      preview,
      keyColIndex: 1,
      numericColIndex: 2,
      maxAllowedValue: 1000,
    );
    expect(audit.blankCount, 4);
    expect(audit.duplicateCount, 1);
    expect(audit.negativeCount, 1);
    expect(audit.thresholdCount, 1);

    final numbered = await autoSvc.bulkTransformColumn(
      filePath: path,
      sheetName: 'Sheet1',
      columnIndex: 0,
      action: BulkColumnAction.autoNumber,
    );
    expect(numbered.affectedCells, 3);
    expect(numbered.preview.sampleRows[2][0], '3');

    final replaced = await autoSvc.bulkTransformColumn(
      filePath: path,
      sheetName: 'Sheet1',
      columnIndex: 3,
      action: BulkColumnAction.findAndReplace,
      findText: 'Unpaid',
      replaceText: 'Paid',
    );
    expect(replaced.affectedCells, 2);
    expect(replaced.preview.sampleRows[1][3], 'Paid');
  });

  test('#7 Voice-to-Row parser maps both named dictation and comma values',
      () {
    final excelSvc = ExcelService();
    final autoSvc = ExcelAutomationService(excelSvc);
    const headers = ['Item', 'Qty', 'Amount', 'Status'];

    final named = autoSvc.parseSpokenRowToColumns(
      spokenText: 'Item Soap, Qty 4 and Amount 180 then Status Paid',
      headers: headers,
    );
    expect(named, {'A': 'Soap', 'B': '4', 'C': '180', 'D': 'Paid'});

    final positional = autoSvc.parseSpokenRowToColumns(
      spokenText: 'Rice, 10, 650',
      headers: headers,
    );
    expect(positional, {'A': 'Rice', 'B': '10', 'C': '650'});
  });

  test('#8 Multi-file Merge combines differing column orders & Split creates tabs',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_merge_split_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final f1 = await excelSvc.createNewWorkbook(
      title: 'Jan',
      sheetName: 'Jan',
      headers: ['Category', 'Amount'],
      initialRows: [
        ['Food', '300'],
        ['Travel', '500'],
      ],
    );
    final f2 = await excelSvc.createNewWorkbook(
      title: 'Feb',
      sheetName: 'Feb',
      headers: ['Amount', 'Category'],
      initialRows: [
        ['200', 'Food'],
      ],
    );

    final merged = await autoSvc.mergeWorkbooksToMaster(
      sourceFilePaths: [f1, f2],
      outputTitle: 'Q1_Master',
      includeSourceColumn: true,
    );
    expect(merged.totalMergedRows, 3);
    expect(merged.preview.headers, ['Category', 'Amount', 'Source File']);
    expect(merged.preview.sampleRows[2][0], 'Food');
    expect(merged.preview.sampleRows[2][1], '200');

    final split = await autoSvc.splitSheetIntoTabsByColumn(
      filePath: merged.filePath,
      sheetName: 'Merged',
      groupColumnIndex: 0,
    );
    expect(split.createdTabs, containsAll(['Food', 'Travel']));
  });

  test('#9 Pivot Summary computes group totals & saves formatted Summary tab',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_pivot_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final path = await excelSvc.createNewWorkbook(
      title: 'Expenses',
      sheetName: 'Expenses',
      headers: ['Category', 'Amount'],
      initialRows: [
        ['Travel', '400'],
        ['Food', '150'],
        ['Travel', '600'],
      ],
    );
    final preview = await excelSvc.inspectWorkbook(path);
    final pivot = autoSvc.buildPivotSummary(
      preview,
      groupColIndex: 0,
      valueColIndex: 1,
    );
    expect(pivot.grandTotal, 1150);
    expect(pivot.buckets.first.category, 'Travel');
    expect(pivot.buckets.first.sum, 1000);
    expect(pivot.buckets.first.rowCount, 2);

    final savedTab = await autoSvc.savePivotSummaryTab(
      filePath: path,
      summary: pivot,
    );
    expect(savedTab.sheetNames, contains('Pivot_Summary'));
    expect(savedTab.sampleRows.last[0], 'GRAND TOTAL');
    expect(savedTab.sampleRows.last[2], '1150');
  });

  test('#10 Filtered Search/Sort preserves exact row indices & builds WhatsApp summary',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_filter_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final path = await excelSvc.createNewWorkbook(
      title: 'Stock',
      sheetName: 'Stock',
      headers: ['Item', 'Amount'],
      initialRows: [
        ['Sugar', '120'],
        ['Coffee', '450'],
        ['Tea', '220'],
      ],
    );
    final preview = await excelSvc.inspectWorkbook(path);
    final sorted = autoSvc.filterAndSortPreviewRows(
      preview,
      sortColumnIndex: 1,
      sortOrder: PreviewSortOrder.desc,
    );
    expect(sorted.rows.first[0], 'Coffee');
    expect(sorted.sheetRowIndices.first, 2); // Original row index of Coffee in sheet

    final whatsapp = autoSvc.buildWhatsAppTextSummary(preview);
    expect(whatsapp, contains('*Stock*'));
    expect(whatsapp, contains('Total: 790'));
  });

  testWidgets('ExcelPreviewSheet & SetupScreen template presets render without overflow at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: 'Shop_Ledger.xlsx',
      fileName: 'Shop_Ledger.xlsx',
      sheetNames: ['Daily', 'Summary'],
      activeSheet: 'Daily',
      headers: ['Item', 'Qty', 'Amount'],
      sampleRows: [
        ['Milk', '2', '64'],
        ['Bread', '1', '45'],
      ],
      keyToRowIndex: {'MILK': 1, 'BREAD': 2},
      totalDataRows: 2,
      sampleRowSheetIndices: [1, 2],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showExcelWorkbookPreviewSheet(context, preview),
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    // Uncluttered sheet view hides dense tool chips until user opens Tools & Style
    expect(find.text('Tools & Style'), findsOneWidget);
    expect(find.text('Add Row'), findsOneWidget);
    expect(find.text('Formulas'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Tools & Style'));
    await tester.pumpAndSettle();
    expect(find.text('Excel Tools & Style'), findsOneWidget);
    expect(find.text('Excel Font & Header Style'), findsOneWidget);
    expect(find.text('Auto Formulas & Totals'), findsOneWidget);
    expect(find.text('Magic Clean'), findsOneWidget);
    expect(find.text('Pivot Insights Summary'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Close Tools drawer, then Done on ExcelPreviewSheet
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Also verify SetupScreen template chips render cleanly
    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: SetupScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  test('#11 Formula evaluator resolves nested =B2*C2 + =SUM(D2:D3) & WhatsApp text parser + row/col ops',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_formula_eval_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc =
        ExcelAutomationService(excelSvc, documentsDirectoryProvider: () async => tmp);

    final path = await excelSvc.createNewWorkbook(
      title: 'Invoices',
      sheetName: 'Sales',
      headers: ['InvNo', 'Qty', 'Price', 'Status'],
      initialRows: [
        ['INV-101', '2', '50', 'Paid'],
        ['INV-102', '4', '100', 'Paid'],
      ],
    );

    final withCalc = await autoSvc.addCalculatedFormulaColumn(
      filePath: path,
      sheetName: 'Sales',
      newColumnHeader: 'Total',
      operation: CalculatedColumnFormula.multiply,
      colAIndex: 1,
      colBIndex: 2,
    );
    final withSum = await autoSvc.addFormulaTotalRow(
      filePath: path,
      sheetName: 'Sales',
      numericColumnIndices: [4],
      kind: FormulaSummaryKind.sum,
    );

    final evaluated = autoSvc.evaluateSheetValues(withSum);
    expect(evaluated[0][4], '100');
    expect(evaluated[1][4], '400');
    expect(evaluated[2][4], '500');

    // Summary stats ignore the SUM total row so it doesn't double-count 500 + 500 = 1000
    final stats = autoSvc.computeColumnSummaries(withSum);
    expect(stats[4].sum, 500);
    expect(stats[4].numericCount, 2);

    // Smart auto-ID + recurring choice suggestions
    expect(autoSvc.suggestNextValueForColumn(withCalc, 0), 'INV-103');
    expect(autoSvc.suggestTopChoicesForColumn(withCalc, 3), contains('Paid'));

    // Duplicate & delete row + add column
    final duped = await autoSvc.duplicateRowAt(
      filePath: path,
      sheetName: 'Sales',
      sheetRowIndex: 1,
    );
    expect(duped.totalDataRows, 4);
    final deleted = await autoSvc.deleteRowAt(
      filePath: path,
      sheetName: 'Sales',
      sheetRowIndex: 2,
    );
    expect(deleted.totalDataRows, 3);
    final withDisc = await autoSvc.addColumnToSheet(
      filePath: path,
      sheetName: 'Sales',
      headerName: 'Remarks',
      defaultValue: 'OK',
    );
    expect(withDisc.headers, contains('Remarks'));

    // Multi-format WhatsApp / SMS text -> rows parser
    final parsed = autoSvc.parseTextBlockToRows('''
• Milk - 64
2. Coffee, 2, 180
Sugar\t3\t120
Rice ₹320
''');
    expect(parsed.length, 4);
    expect(parsed[0], ['Milk', '64']);
    expect(parsed[1], ['Coffee', '2', '180']);
    expect(parsed[2], ['Sugar', '3', '120']);
    expect(parsed[3], ['Rice', '320']);
  });

  test('#12 ExcelFormattingOptions applies Times New Roman, chosen Header Color, and Normal White plain style',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_fmt_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(
      documentsDirectoryProvider: () async => tmp,
      defaultFormatting: const ExcelFormattingOptions(
        fontFamily: 'Times New Roman',
        headerBgHex: '#059669',
        headerTextHex: '#FFFFFF',
        plainWhite: false,
      ),
    );

    final path = await excelSvc.createNewWorkbook(
      title: 'Styled',
      sheetName: 'Report',
      headers: ['ID', 'Name', 'Amount'],
      initialRows: [
        ['1', 'Arun', '500'],
        ['2', 'Bala', '700'],
      ],
    );

    final book1 = Excel.decodeBytes(await File(path).readAsBytes());
    final hdrCell1 = book1['Report']
        .cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0));
    expect(hdrCell1.cellStyle?.fontFamily, 'Times New Roman');
    expect(
      hdrCell1.cellStyle?.backgroundColor.colorHex.toUpperCase(),
      contains('059669'),
    );

    // Reformat to Normal White (plain clean white headers & rows with Times New Roman)
    await excelSvc.reformatWorkbook(
      filePath: path,
      sheetName: 'Report',
      formatting: const ExcelFormattingOptions.normalWhite(
        fontFamily: 'Times New Roman',
        headerFontSize: 14,
        dataFontSize: 14,
      ),
    );
    final book2 = Excel.decodeBytes(await File(path).readAsBytes());
    final sheet2 = book2['Report'];
    final hdrCell2 =
        sheet2.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0));
    final oddRowCell2 =
        sheet2.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 2));
    expect(hdrCell2.cellStyle?.isBold, isTrue);
    expect(hdrCell2.cellStyle?.fontFamily, 'Times New Roman');
    expect(hdrCell2.cellStyle?.fontSize, 14);
    expect(hdrCell2.cellStyle?.wrap, TextWrapping.WrapText);
    expect(sheet2.getColumnWidth(0) >= 14.0, isTrue);
    expect(sheet2.getRowHeight(0) >= 30.0, isTrue);
    expect(
      hdrCell2.cellStyle?.backgroundColor.colorHex.toUpperCase(),
      contains('FFFFFF'),
    );
    expect(
      oddRowCell2.cellStyle?.backgroundColor.colorHex.toUpperCase(),
      contains('FFFFFF'),
    );
  });

  testWidgets('ExcelFormatSheet renders Times New Roman & Normal White / Header Color picker cleanly at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: FilledButton(
                  onPressed: () => showExcelFormattingSheet(context, ref),
                  child: const Text('Pick Excel Style'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pick Excel Style'));
    await tester.pumpAndSettle();

    expect(find.text('Excel Format & Header Style'), findsOneWidget);
    expect(find.text('Times New Roman'), findsOneWidget);
    expect(find.text('Normal White'), findsWidgets);
    expect(find.text('Emerald Green'), findsOneWidget);
    expect(find.text('All Borders'), findsOneWidget);
    expect(find.text('Bold Grid'), findsOneWidget);
    expect(find.text('Outer Box'), findsOneWidget);
    expect(find.text('Custom 2-Color & Hex Code Picker'), findsOneWidget);

    await tester.ensureVisible(find.text('Bold Grid'));
    await tester.tap(find.text('Bold Grid'));
    await tester.pumpAndSettle();

    final hexField = find.byType(TextField).first;
    await tester.ensureVisible(hexField);
    await tester.enterText(hexField, '#7C3AED');
    await tester.ensureVisible(find.text('Apply Hex'));
    await tester.tap(find.text('Apply Hex'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  test('#12b ExcelBorderMode & Dual-Color styling writes All Borders, Outer Box, No Borders & custom hex colors',
      () async {
    expect(ExcelFormattingOptions.normalizeHexColor('7c3aed'), '#7C3AED');
    expect(ExcelFormattingOptions.normalizeHexColor('#0f0'), '#00FF00');
    expect(ExcelFormattingOptions.normalizeHexColor('invalid'), isNull);
    expect(ExcelFormattingOptions.contrastTextHexFor('#1D4ED8'), '#FFFFFF');
    expect(ExcelFormattingOptions.contrastTextHexFor('#FEF3C7'), '#0F172A');

    final tmp = await Directory.systemTemp.createTemp('sms_borders_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final path = await excelSvc.createNewWorkbook(
      title: 'BordersTest',
      sheetName: 'Sheet1',
      headers: ['ID', 'Name', 'Amount'],
      initialRows: [
        ['1', 'Arun', '500'],
        ['2', 'Bala', '700'],
      ],
    );

    // Thick All Borders + Custom Dual Color (Header #7C3AED, Stripe #EDE9FE, Border #334155)
    await excelSvc.reformatWorkbook(
      filePath: path,
      sheetName: 'Sheet1',
      formatting: const ExcelFormattingOptions(
        headerBgHex: '#7C3AED',
        headerTextHex: '#FFFFFF',
        stripeBgHex: '#EDE9FE',
        borderColorHex: '#334155',
        borderMode: ExcelBorderMode.thickAllBorders,
      ),
    );
    final b1 = Excel.decodeBytes(await File(path).readAsBytes())['Sheet1'];
    final r2c0 = b1.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 2));
    expect(r2c0.cellStyle?.leftBorder.borderStyle, BorderStyle.Medium);
    expect(r2c0.cellStyle?.rightBorder.borderStyle, BorderStyle.Medium);
    expect(r2c0.cellStyle?.bottomBorder.borderStyle, BorderStyle.Medium);
    expect(
      r2c0.cellStyle?.backgroundColor.colorHex.toUpperCase(),
      contains('EDE9FE'),
    );

    // Outer Box only -> outer left/right border present, inner divider border is None
    await excelSvc.reformatWorkbook(
      filePath: path,
      sheetName: 'Sheet1',
      formatting: const ExcelFormattingOptions(
        borderMode: ExcelBorderMode.outerAndHeader,
        borderColorHex: '#1D4ED8',
      ),
    );
    final b2 = Excel.decodeBytes(await File(path).readAsBytes())['Sheet1'];
    final d1c0 = b2.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1));
    final d1c1 = b2.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: 1));
    expect(d1c0.cellStyle?.leftBorder.borderStyle, BorderStyle.Medium);
    expect(d1c0.cellStyle?.rightBorder.borderStyle, anyOf(isNull, BorderStyle.None));
    expect(d1c1.cellStyle?.leftBorder.borderStyle, anyOf(isNull, BorderStyle.None));

    // No Borders -> all borders None
    await excelSvc.reformatWorkbook(
      filePath: path,
      sheetName: 'Sheet1',
      formatting: const ExcelFormattingOptions(borderMode: ExcelBorderMode.none),
    );
    final b3 = Excel.decodeBytes(await File(path).readAsBytes())['Sheet1'];
    final h3 = b3.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0));
    expect(h3.cellStyle?.bottomBorder.borderStyle, anyOf(isNull, BorderStyle.None));
    expect(h3.cellStyle?.leftBorder.borderStyle, anyOf(isNull, BorderStyle.None));
  });

  test('AppTheme supports custom dual hex colors', () {
    final c1 = AppTheme.tryParseHexColor('#BE185D')!;
    final c2 = AppTheme.tryParseHexColor('0ea5e9')!;
    final light = AppTheme.light(
      customColors: CustomThemeColors(primary: c1, accent: c2),
    );
    expect(light.colorScheme.primary.toARGB32(), c1.toARGB32());
    expect(light.colorScheme.secondary.toARGB32(), c2.toARGB32());
    expect(AppTheme.toHexString(c1), '#BE185D');
  });

  test('#13 prepareFreshShareCopy exports latest cell edits with custom font & size into a fresh unique file',
      () async {
    final tmp = await Directory.systemTemp.createTemp('excel_share_test_');
    final shareTmp = await Directory.systemTemp.createTemp('excel_share_out_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
      if (await shareTmp.exists()) await shareTmp.delete(recursive: true);
    });

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final path = await excelSvc.createNewWorkbook(
      title: 'Invoices',
      sheetName: 'Sheet1',
      headers: ['ID', 'Item', 'Amount'],
      initialRows: [
        ['1', 'Notebook', '100'],
      ],
    );

    final share1 = await excelSvc.prepareFreshShareCopy(
      filePath: path,
      sheetName: 'Sheet1',
      shareBaseDir: shareTmp,
    );

    // Edit cell & switch font to Arial 16pt before 2nd share
    await excelSvc.updateCellDirect(
      filePath: path,
      sheetName: 'Sheet1',
      rowIndex: 1,
      colIndex: 2,
      value: '999',
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final share2 = await excelSvc.prepareFreshShareCopy(
      filePath: path,
      sheetName: 'Sheet1',
      shareBaseDir: shareTmp,
      formatting: const ExcelFormattingOptions(
        fontFamily: 'Arial',
        headerFontSize: 16,
        dataFontSize: 16,
      ),
    );

    expect(share2, isNot(equals(share1)));
    expect(await File(share2).exists(), isTrue);
    final decoded = Excel.decodeBytes(await File(share2).readAsBytes());
    final editedCell = decoded['Sheet1']
        .cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 1));
    expect(editedCell.value.toString(), '999');
    expect(editedCell.cellStyle?.fontFamily, 'Arial');
    expect(editedCell.cellStyle?.fontSize, 16);
  });

  testWidgets('ShareExcelWorkbookSheet lets user pick flexible Font & Size (9..18) cleanly at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: 'Expenses.xlsx',
      fileName: 'Expenses.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: ['ID', 'Item', 'Amount'],
      sampleRows: [
        ['1', 'Pen', '50'],
      ],
      keyToRowIndex: {'1': 1},
      totalDataRows: 1,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: FilledButton(
                  onPressed: () => shareExcelWorkbookSheet(
                    context,
                    ref,
                    preview: preview,
                  ),
                  child: const Text('Open Share Sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Share Sheet'));
    await tester.pumpAndSettle();

    expect(find.text('Share Excel (.xlsx)'), findsOneWidget);
    expect(find.text('Arial'), findsOneWidget);
    expect(find.text('16'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);
    expect(find.text('Share .xlsx Now'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('bulkTransformColumn with columnIndex -1 replaces across all columns',
      () async {
    final tmp = await Directory.systemTemp.createTemp('sms_find_all_');
    addTearDown(() => tmp.delete(recursive: true));

    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
    final autoSvc = ExcelAutomationService(
      excelSvc,
      documentsDirectoryProvider: () async => tmp,
    );
    final filePath = await excelSvc.createNewWorkbook(
      title: 'find_all',
      sheetName: 'Sheet1',
      headers: ['Code', 'Status', 'Notes'],
      initialRows: [
        ['A1', 'pending', 'pending check'],
        ['A2', 'done', 'Pending ok'],
      ],
    );

    final res = await autoSvc.bulkTransformColumn(
      filePath: filePath,
      sheetName: 'Sheet1',
      columnIndex: -1,
      action: BulkColumnAction.findAndReplace,
      findText: 'pending',
      replaceText: 'paid',
      caseSensitive: false,
    );

    expect(res.affectedCells, 3);
    expect(res.preview.sampleRows[0][1], 'paid');
    expect(res.preview.sampleRows[0][2], 'paid check');
    expect(res.preview.sampleRows[1][2], 'paid ok');
  });

  testWidgets(
      'ExcelPreviewSheet highlights search matches and calculates live SUM for cell-to-cell selection at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: 'expenses.xlsx',
      fileName: 'Expenses.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: ['ID', 'Item', 'Amount'],
      sampleRows: [
        ['INV-101', 'Paper', '850'],
        ['INV-102', 'Ink', '320'],
      ],
      sampleRowSheetIndices: [1, 2],
      keyToRowIndex: {'INV-101': 1, 'INV-102': 2},
      totalDataRows: 2,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showExcelWorkbookPreviewSheet(context, preview),
                  child: const Text('Open Editor'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Editor'));
    await tester.pumpAndSettle();

    // 1. Search highlight keeps context visible & shows 1/1 match
    await tester.tap(find.byTooltip('Search, highlight & totals'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Find & highlight cell...'),
      '320',
    );
    await tester.pumpAndSettle();

    expect(find.text('1/1'), findsOneWidget);
    expect(find.text('Highlight Cells'), findsOneWidget);
    expect(find.text('INV-101'), findsOneWidget);

    // 2. Range selection computes live SUM for C2:C3 (850 + 320 = 1170)
    await tester.tap(find.byTooltip('Select Cells, Rows & Sum'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('850').last);
    await tester.tap(find.text('850').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('320').last);
    await tester.tap(find.text('320').last);
    await tester.pumpAndSettle();

    expect(find.text('C2:C3 • 2 cells'), findsOneWidget);
    expect(find.textContaining('SUM: 1170'), findsOneWidget);
    expect(find.text('=SUM'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Formula evaluator handles comma-separated SUM, percentages (%), and unary minus cleanly', () {
    final autoSvc = ExcelAutomationService(ExcelService());
    const preview = ExcelWorkbookPreview(
      filePath: 'calc.xlsx',
      fileName: 'Calc.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: ['Item', 'Qty', 'Price', 'Result'],
      sampleRows: [
        ['Pen', '10', '200', '=B2*18%'],
        ['Book', '20', '300', '=SUM(C2, C3)'],
        ['Neg', '5', '15', '=-(B4+C4)'],
      ],
      sampleRowSheetIndices: [1, 2, 3],
      keyToRowIndex: {},
      totalDataRows: 3,
    );
    final evalRows = autoSvc.evaluateSheetValues(preview);
    expect(evalRows[0][3], '1.8');
    expect(evalRows[1][3], '500');
    expect(evalRows[2][3], '-20');
  });

  testWidgets('ExcelPreviewSheet inline formula bar supports tap-to-edit & tap-cell reference building at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const preview = ExcelWorkbookPreview(
      filePath: 'inline_fx.xlsx',
      fileName: 'InlineFx.xlsx',
      sheetNames: ['Sheet1'],
      activeSheet: 'Sheet1',
      headers: ['Item', 'Cost', 'Total'],
      sampleRows: [
        ['Paper', '850', ''],
        ['Ink', '320', ''],
      ],
      sampleRowSheetIndices: [1, 2],
      keyToRowIndex: {'PAPER': 1, 'INK': 2},
      totalDataRows: 2,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showExcelWorkbookPreviewSheet(context, preview),
                  child: const Text('Open Inline'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Inline'));
    await tester.pumpAndSettle();

    // 1. Tap Ink's cost cell ('320') -> inline formula bar opens directly without blocking sheet
    await tester.tap(find.text('320').last);
    await tester.pumpAndSettle();
    expect(find.text('B3'), findsOneWidget);
    expect(find.text('fx'), findsOneWidget);
    expect(find.byTooltip('Save cell'), findsOneWidget);

    // 2. Tap fx to enter formula mode -> tap 850 (B2) -> tap '+' -> tap 320 (B3)
    await tester.tap(find.text('fx'));
    await tester.pumpAndSettle();
    expect(find.text('Tap cell = add ref'), findsOneWidget);

    await tester.tap(find.text('850').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('+'));
    await tester.pumpAndSettle();

    final barField = find.byType(TextField).last;
    expect(tester.widget<TextField>(barField).controller?.text, '=B2+');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ExcelPreviewSheet clears inline formula bar when switching worksheet tabs',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    late Directory tmp;
    late ExcelService excelSvc;
    late ExcelWorkbookPreview ordersPreview;
    late ExcelWorkbookPreview summaryPreview;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('sms_tab_reset_');
      excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
      final filePath = await excelSvc.createNewWorkbook(
        title: 'tab_reset',
        sheetName: 'Orders',
        headers: ['Item', 'Cost'],
        initialRows: [
          ['Paper', '850'],
          ['Ink', '320'],
        ],
      );
      await excelSvc.createNewSheetTab(
        filePath: filePath,
        newSheetName: 'Summary',
        headers: ['Metric', 'Amount'],
      );
      ordersPreview = await excelSvc.inspectWorkbook(
        filePath,
        preferredSheet: 'Orders',
      );
      summaryPreview = await excelSvc.inspectWorkbook(
        filePath,
        preferredSheet: 'Summary',
      );
    });
    addTearDown(() => tester.runAsync(() => tmp.delete(recursive: true)));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          excelServiceProvider.overrideWithValue(excelSvc),
          workspaceProvider.overrideWith(
            () => _TabTestWorkspaceNotifier({
              'Orders': ordersPreview,
              'Summary': summaryPreview,
            }, ordersPreview),
          ),
        ],
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () =>
                      showExcelWorkbookPreviewSheet(context, ordersPreview),
                  child: const Text('Open Workbook'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Workbook'));
    await tester.pumpAndSettle();

    // Activate inline cell on Orders tab
    await tester.tap(find.text('320').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Save cell'), findsOneWidget);

    // Switch to Summary tab -> inline bar must dismiss instead of holding stale Orders cell
    await tester.tap(find.text('Summary'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Save cell'), findsNothing);
    expect(find.text('A • Metric'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(320, 568), Size(360, 640), Size(412, 915)]) {
    testWidgets(
        'Find & Replace bottom sheet buttons stay single-line without wrapping or overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const preview = ExcelWorkbookPreview(
        filePath: 'quick_scan.xlsx',
        fileName: 'Quick_Scan.xlsx',
        sheetNames: ['Sheet1'],
        activeSheet: 'Sheet1',
        headers: ['Name', 'Amount', 'Status'],
        sampleRows: [
          ['Ravi', '100', 'Pending'],
          ['Anu', '250', 'Paid'],
        ],
        sampleRowSheetIndices: [1, 2],
        keyToRowIndex: {'Ravi': 1, 'Anu': 2},
        totalDataRows: 2,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: SmartMarkScanApp(
            homeOverride: Scaffold(
              body: Builder(
                builder: (ctx) => Consumer(
                  builder: (ctx, ref, _) => Center(
                    child: FilledButton(
                      onPressed: () => showBulkFillAndReplaceSheet(
                        ctx,
                        ref,
                        preview,
                        initialAction: BulkColumnAction.findAndReplace,
                        onHighlightMatches: (_) {},
                      ),
                      child: const Text('Open Find Replace'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Find Replace'));
      await tester.pumpAndSettle();

      expect(find.text('Highlight'), findsOneWidget);
      expect(find.text('Replace All'), findsOneWidget);
      // Verify Highlight text never wraps onto 2 lines like "Highlig\nht"
      expect(tester.getSize(find.text('Highlight')).height, lessThan(26));
      expect(tester.getSize(find.text('Replace All')).height, lessThan(26));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Share Excel sheet lets owner pick Edit / View Only / Restricted cleanly on mobile (360x640)',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const preview = ExcelWorkbookPreview(
        filePath: 'C:/tmp/share_access.xlsx',
        fileName: 'Share_Access.xlsx',
        sheetNames: ['Sheet1'],
        activeSheet: 'Sheet1',
        headerRowIndex: 0,
        headers: ['Item', 'Amount'],
        sampleRows: [
          ['Pens', '120'],
        ],
        sampleRowSheetIndices: [1],
        keyColumnLetter: 'A',
        keyToRowIndex: {'Pens': 1},
        totalDataRows: 1,
      );
      final policy = SheetAccessPolicy(
        sheetKey: 'local:share_access.xlsx',
        sheetLabel: 'Share_Access.xlsx',
        accessMode: SheetAccessMode.edit,
        ownerId: 'USR-LOCAL-01',
        ownerName: 'Sheet Owner',
        ownerEmail: 'owner@gmail.com',
        updatedAt: DateTime(2026, 12, 15),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workspaceProvider.overrideWith(
              () => _AccessTestWorkspaceNotifier(preview, policy),
            ),
          ],
          child: SmartMarkScanApp(
            homeOverride: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: FilledButton(
                    onPressed: () => shareExcelWorkbookSheet(
                      context,
                      ref,
                      preview: preview,
                    ),
                    child: const Text('Open Share Access'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Share Access'));
      await tester.pumpAndSettle();

      expect(find.text('Share Access & Restrictions'), findsOneWidget);
      expect(find.text('Edit Access'), findsOneWidget);
      expect(find.text('View Only'), findsOneWidget);
      expect(find.text('Restricted'), findsOneWidget);
      expect(find.text('Create Sheet Link & Copy'), findsOneWidget);

      await tester.ensureVisible(find.text('Restricted'));
      await tester.tap(find.text('Restricted'));
      await tester.pumpAndSettle();

      expect(find.text('Allowed Editor Emails'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'ExcelPreviewSheet displays View Only banner, opens Read-Only cell inspector, and lets owner Enable Edit in 1 tap',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const preview = ExcelWorkbookPreview(
        filePath: 'C:/tmp/view_only_preview.xlsx',
        fileName: 'View_Only.xlsx',
        sheetNames: ['Sheet1'],
        activeSheet: 'Sheet1',
        headerRowIndex: 0,
        headers: ['Name', 'Amount'],
        sampleRows: [
          ['Arun', '250'],
        ],
        sampleRowSheetIndices: [1],
        keyColumnLetter: 'A',
        keyToRowIndex: {'Arun': 1},
        totalDataRows: 1,
      );
      final viewPolicy = SheetAccessPolicy(
        sheetKey: 'local:view_only_preview.xlsx',
        sheetLabel: 'View_Only.xlsx',
        accessMode: SheetAccessMode.viewOnly,
        ownerId: 'USR-LOCAL-01',
        ownerName: 'Sheet Owner',
        ownerEmail: 'owner@gmail.com',
        updatedAt: DateTime(2026, 12, 15),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workspaceProvider.overrideWith(
              () => _AccessTestWorkspaceNotifier(preview, viewPolicy),
            ),
          ],
          child: SmartMarkScanApp(
            homeOverride: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () =>
                        showExcelWorkbookPreviewSheet(context, preview),
                    child: const Text('Open View Only Workbook'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open View Only Workbook'));
      await tester.pumpAndSettle();

      expect(find.text('View Only • Owner: Sheet Owner'), findsOneWidget);
      expect(find.text('Enable Edit'), findsWidgets);

      // Tapping a cell in View Only mode opens the Read-Only inspector instead of edit keyboard bar
      await tester.tap(find.text('250').first);
      await tester.pumpAndSettle();
      expect(find.text('Enable Edit Access'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);

      await tester.tap(find.text('Enable Edit Access'));
      await tester.pumpAndSettle();

      expect(find.text('View Only • Owner: Sheet Owner'), findsNothing);
      expect(find.text('Add Row'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test(
        'ExcelService.renameWorkbookFile and exportWorkbookPreviewToCsv keep disk filename & CSV export accurate',
        () async {
      final tmp = await Directory.systemTemp.createTemp('sms_rename_csv_');
      addTearDown(() => tmp.delete(recursive: true));
      final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);

      final path = await excelSvc.createNewWorkbook(
        title: 'Old_Title',
        sheetName: 'Ledger',
        headers: ['Item', 'Amount'],
        initialRows: [
          ['Sugar', '120'],
        ],
      );
      final renamed = await excelSvc.renameWorkbookFile(
        sourcePath: path,
        newTitle: 'Shop Monthly Budget',
      );
      expect(File(renamed).existsSync(), isTrue);
      expect(File(path).existsSync(), isFalse);
      expect(renamed.endsWith('Shop_Monthly_Budget.xlsx'), isTrue);

      final preview = await excelSvc.inspectWorkbook(renamed);
      final csvPath = await excelSvc.exportWorkbookPreviewToCsv(preview);
      final csvText = await File(csvPath).readAsString();
      expect(csvText, contains('Item,Amount'));
      expect(csvText, contains('Sugar,120'));
    });

    testWidgets(
        'ExcelPreviewSheet lets user edit Excel title from AppBar & opens flat Tools & Style options cleanly at 360x640',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const preview = ExcelWorkbookPreview(
        filePath: 'C:/tmp/old_sheet.xlsx',
        fileName: 'Old_Sheet.xlsx',
        sheetNames: ['Sheet1'],
        activeSheet: 'Sheet1',
        headerRowIndex: 0,
        headers: ['Name', 'Total'],
        sampleRows: [
          ['Arun', '500'],
        ],
        sampleRowSheetIndices: [1],
        keyColumnLetter: 'A',
        keyToRowIndex: {'Arun': 1},
        totalDataRows: 1,
      );
      final policy = SheetAccessPolicy(
        sheetKey: 'local:old_sheet.xlsx',
        sheetLabel: 'Old_Sheet.xlsx',
        accessMode: SheetAccessMode.edit,
        ownerId: 'USR-LOCAL-01',
        ownerName: 'Sheet Owner',
        ownerEmail: 'owner@gmail.com',
        updatedAt: DateTime(2026, 12, 15),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workspaceProvider.overrideWith(
              () => _AccessTestWorkspaceNotifier(preview, policy),
            ),
          ],
          child: SmartMarkScanApp(
            homeOverride: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () =>
                        showExcelWorkbookPreviewSheet(context, preview),
                    child: const Text('Open Title Edit Test'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Title Edit Test'));
      await tester.pumpAndSettle();

      // Open Tools & Style -> verifies flat categorized list + Rename action
      await tester.tap(find.text('Tools & Style'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Excel Title (Rename)'), findsOneWidget);
      expect(find.text('Import, Voice & Data Tools'), findsOneWidget);
      expect(find.text('Voice Dictate Row'), findsOneWidget);

      await tester.tap(find.text('Edit Excel Title (Rename)'));
      await tester.pumpAndSettle();

      expect(find.text('Edit Excel Title'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'New_Sales_Sheet');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('New_Sales_Sheet.xlsx'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('ExcelService.updateCellsStyle applies per-cell font & large text size and preserves on edits',
        () async {
      final tmp = await Directory.systemTemp.createTemp('sms_cell_style_');
      addTearDown(() => tmp.delete(recursive: true));

      final excelSvc = ExcelService(documentsDirectoryProvider: () async => tmp);
      final path = await excelSvc.createNewWorkbook(
        title: 'cell_style',
        sheetName: 'Sheet1',
        headers: ['Item', 'Amount'],
        initialRows: [
          ['Alpha', '100'],
          ['Beta', '250'],
        ],
      );

      final styledPreview = await excelSvc.updateCellsStyle(
        filePath: path,
        sheetName: 'Sheet1',
        cells: const [(rowIndex: 1, colIndex: 1)],
        fontFamily: 'Courier New',
        fontSize: 24,
        bold: true,
        italic: true,
        underline: true,
        fontColorHex: '#DC2626',
      );

      final cellInfo =
          styledPreview.cellStyles[ExcelCellStyleInfo.keyFor(1, 1)];
      expect(cellInfo, isNotNull);
      expect(cellInfo!.fontFamily, 'Courier New');
      expect(cellInfo.fontSize, 24);
      expect(cellInfo.bold, isTrue);
      expect(cellInfo.italic, isTrue);
      expect(cellInfo.underline, isTrue);
      expect(cellInfo.fontColorHex, '#DC2626');

      // Edit a different cell and ensure cell (1,1) custom styling survives!
      final afterEdit = await excelSvc.updateCellDirect(
        filePath: path,
        sheetName: 'Sheet1',
        rowIndex: 2,
        colIndex: 1,
        value: '500',
      );
      final preserved = afterEdit.cellStyles[ExcelCellStyleInfo.keyFor(1, 1)];
      expect(preserved?.fontFamily, 'Courier New');
      expect(preserved?.fontSize, 24);
      expect(preserved?.italic, isTrue);
      expect(preserved?.underline, isTrue);
      expect(preserved?.fontColorHex, '#DC2626');
    });

    test('SheetShareLinkPayload creates working roundtrip links with access modes', () {
      const preview = ExcelWorkbookPreview(
        filePath: 'Invoice_Oct.xlsx',
        fileName: 'Invoice_Oct.xlsx',
        sheetNames: ['Billing'],
        activeSheet: 'Billing',
        headers: ['ID', 'Customer', 'Total'],
        sampleRows: [
          ['INV-1', 'Karthik', '1450'],
          ['INV-2', 'Meena', '2900'],
        ],
        keyToRowIndex: {'INV-1': 1, 'INV-2': 2},
        totalDataRows: 2,
        cellStyles: {
          '1:2': ExcelCellStyleInfo(
            fontFamily: 'Consolas',
            fontSize: 20,
            bold: true,
            fontColorHex: '#1D4ED8',
          ),
        },
      );

      final link1 = SheetShareLinkPayload.fromPreview(
        preview: preview,
        linkId: 'LNK-001',
        accessMode: SheetAccessMode.viewOnly,
        ownerName: 'Nanthi',
        ownerEmail: 'nanthi@gmail.com',
      ).toShareableLink();

      final link2 = SheetShareLinkPayload.fromPreview(
        preview: preview,
        linkId: 'LNK-002',
        accessMode: SheetAccessMode.restricted,
        ownerName: 'Nanthi',
        ownerEmail: 'nanthi@gmail.com',
        allowedEditorEmails: const ['editor@gmail.com'],
      ).toShareableLink();

      expect(link1, startsWith('smartexcel://sheet?v=1&d='));
      expect(link2, isNot(equals(link1)));

      // Simulate WhatsApp share text wrapping the link.
      final parsedView = SheetShareLinkPayload.tryParseShareableLink(
        'Invoice_Oct.xlsx (View Only)\nOpen here: $link1',
      );
      expect(parsedView, isNotNull);
      expect(parsedView!.accessMode, SheetAccessMode.viewOnly);
      expect(parsedView.title, 'Invoice_Oct');
      expect(parsedView.rows.length, 2);
      expect(parsedView.cellStyles['1:2']?.fontSize, 20);
      expect(parsedView.cellStyles['1:2']?.fontFamily, 'Consolas');

      final parsedRestricted = SheetShareLinkPayload.tryParseShareableLink(link2);
      expect(parsedRestricted?.accessMode, SheetAccessMode.restricted);
      expect(parsedRestricted?.allowedEditorEmails, ['editor@gmail.com']);
    });

    test('All Excel font presets & extended text sizes render distinctly', () {
      expect(ExcelFormattingOptions.fontPresets.length, greaterThanOrEqualTo(20));
      expect(ExcelFormattingOptions.fontPresets, containsAll([
        'Times New Roman',
        'Calibri',
        'Arial',
        'Consolas',
        'Courier New',
        'Impact',
        'NotoSansTamil',
      ]));
      expect(ExcelFormattingOptions.fontSizePresets, containsAll([8, 12, 18, 24, 36, 48, 72]));
      expect(AppTheme.excelTextStyleFor('Courier New').fontFamily, 'monospace');
      expect(AppTheme.excelTextStyleFor('Times New Roman').fontFamily, 'serif');
      expect(AppTheme.excelTextStyleFor('NotoSansTamil').fontFamily, 'NotoSansTamil');
    });

    testWidgets('CompactFontAndSizePicker opens filterable font & size sheets cleanly at 360x640',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const preview = ExcelWorkbookPreview(
        filePath: 'CompactTest.xlsx',
        fileName: 'CompactTest.xlsx',
        sheetNames: ['Sheet1'],
        activeSheet: 'Sheet1',
        headers: ['ID', 'Item', 'Amount'],
        sampleRows: [
          ['1', 'Notebook', '120'],
        ],
        keyToRowIndex: {'1': 1},
        totalDataRows: 1,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: SmartMarkScanApp(
            homeOverride: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: FilledButton(
                    onPressed: () => shareExcelWorkbookSheet(
                      context,
                      ref,
                      preview: preview,
                    ),
                    child: const Text('Open Compact Share'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Compact Share'));
      await tester.pumpAndSettle();

      expect(find.text('Share Excel (.xlsx)'), findsOneWidget);
      expect(find.text('All (24)'), findsOneWidget);
      expect(find.text('11 pt'), findsOneWidget);
      // Verify bottom CTA and Share Access are compact enough to be present cleanly.
      expect(find.text('Share .xlsx Now'), findsOneWidget);

      await tester.tap(find.text('All (24)'));
      await tester.pumpAndSettle();

      expect(find.text('Filter & Choose Font (24)'), findsOneWidget);
      await tester.tap(find.text('Mono'));
      await tester.pumpAndSettle();
      expect(find.text('Consolas'), findsOneWidget);
      expect(find.text('Courier New'), findsOneWidget);

      await tester.tap(find.text('Consolas'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

class _AccessTestWorkspaceNotifier extends WorkspaceNotifier {
  final ExcelWorkbookPreview _initialPreview;
  final SheetAccessPolicy _initialPolicy;
  _AccessTestWorkspaceNotifier(this._initialPreview, this._initialPolicy);

  @override
  ScanWorkspaceState build() => ScanWorkspaceState(
        excelPreview: _initialPreview,
        activeSheetPolicy: _initialPolicy,
      );

  @override
  Future<ExcelWorkbookPreview?> renameActiveWorkbookTitle(
    String newTitle, {
    ScanSession? targetSession,
  }) async {
    final clean = newTitle.trim();
    final updated = ExcelWorkbookPreview(
      filePath: _initialPreview.filePath,
      fileName: clean.endsWith('.xlsx') ? clean : '$clean.xlsx',
      sheetNames: _initialPreview.sheetNames,
      activeSheet: _initialPreview.activeSheet,
      headerRowIndex: _initialPreview.headerRowIndex,
      headers: _initialPreview.headers,
      sampleRows: _initialPreview.sampleRows,
      sampleRowSheetIndices: _initialPreview.sampleRowSheetIndices,
      keyColumnLetter: _initialPreview.keyColumnLetter,
      keyToRowIndex: _initialPreview.keyToRowIndex,
      totalDataRows: _initialPreview.totalDataRows,
    );
    state = state.copyWith(excelPreview: updated);
    return updated;
  }

  @override
  Future<void> updateActiveSheetAccessMode({
    required SheetAccessMode mode,
    List<String>? allowedEditorEmails,
    bool syncRemotePermissions = true,
  }) async {
    state = state.copyWith(
      activeSheetPolicy: state.activeSheetPolicy?.copyWith(
        accessMode: mode,
        allowedEditorEmails:
            allowedEditorEmails ?? state.activeSheetPolicy?.allowedEditorEmails,
      ),
    );
  }
}

class _TabTestWorkspaceNotifier extends WorkspaceNotifier {
  final Map<String, ExcelWorkbookPreview> _tabs;
  final ExcelWorkbookPreview _initial;
  _TabTestWorkspaceNotifier(this._tabs, this._initial);

  @override
  ScanWorkspaceState build() => ScanWorkspaceState(excelPreview: _initial);

  @override
  Future<ExcelWorkbookPreview> loadWorkbookFromPath(
    String filePath, {
    String? preferredSheet,
  }) async {
    final p = _tabs[preferredSheet] ?? _initial;
    state = state.copyWith(excelPreview: p);
    return p;
  }
}
