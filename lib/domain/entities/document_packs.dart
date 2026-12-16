import 'dart:convert';

import 'scanning.dart';
import 'templates.dart';

/// Ready-made 1-tap Document Packs for global business, finance, education & CRM workflows.
class DocumentPack {
  final String id;
  final String title;
  final String subtitle;
  final String category;
  final String defaultSheetName;
  final String aiHintContext;
  final ScanMode defaultMode;
  final List<ColumnRule> columns;

  const DocumentPack({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    this.defaultSheetName = 'Sheet1',
    required this.aiHintContext,
    this.defaultMode = ScanMode.table,
    required this.columns,
  });

  List<String> get headers => columns.map((c) => c.headerName).toList();

  Map<String, dynamic> toJson() => {
        'v': 1,
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'category': category,
        'defaultSheetName': defaultSheetName,
        'aiHintContext': aiHintContext,
        'defaultMode': defaultMode.name,
        'columns': columns
            .map(
              (c) => {
                'col': c.excelColumnLetter,
                'header': c.headerName,
                'type': c.valueType.name,
              },
            )
            .toList(),
      };

  /// Encodes this pack as a shareable `smartexcel://pack?...` link.
  String toShareableLink() {
    final encoded = base64Url.encode(utf8.encode(jsonEncode(toJson())));
    return 'smartexcel://pack?d=$encoded';
  }

  static DocumentPack? tryParseShareableLink(String rawInput) {
    var payload = rawInput.trim();
    if (payload.isEmpty) return null;
    try {
      if (payload.startsWith('smartexcel://')) {
        final uri = Uri.tryParse(payload);
        final d = uri?.queryParameters['d'];
        if (d == null || d.isEmpty) return null;
        payload = utf8.decode(base64Url.decode(base64Url.normalize(d)));
      }
      final map = jsonDecode(payload);
      if (map is! Map<String, dynamic>) return null;
      final colsRaw = (map['columns'] as List<dynamic>?) ?? const [];
      final cols = <ColumnRule>[];
      for (var i = 0; i < colsRaw.length; i++) {
        final c = colsRaw[i];
        if (c is! Map<String, dynamic>) continue;
        cols.add(
          ColumnRule(
            excelColumnLetter: (c['col'] as String?) ??
                String.fromCharCode(65 + (i % 26)),
            headerName: (c['header'] as String?) ?? 'Column ${i + 1}',
            valueType: ColumnValueType.values.firstWhere(
              (t) => t.name == c['type'],
              orElse: () => ColumnValueType.text,
            ),
          ),
        );
      }
      if (cols.isEmpty) return null;
      return DocumentPack(
        id: (map['id'] as String?) ??
            'PACK-${DateTime.now().millisecondsSinceEpoch}',
        title: (map['title'] as String?) ?? 'Shared Sheet Pack',
        subtitle: (map['subtitle'] as String?) ?? 'Imported template pack',
        category: (map['category'] as String?) ?? 'Custom',
        defaultSheetName: (map['defaultSheetName'] as String?) ?? 'Sheet1',
        aiHintContext: (map['aiHintContext'] as String?) ??
            cols.map((c) => c.headerName).join(', '),
        defaultMode: ScanMode.values.firstWhere(
          (m) => m.name == map['defaultMode'],
          orElse: () => ScanMode.table,
        ),
        columns: cols,
      );
    } catch (_) {
      return null;
    }
  }

  static String encodeTableTemplateLink(TableTemplate tpl) {
    final cols = tpl.excelMapping.detectedColumnToExcel.entries
        .map(
          (e) => {
            'col': e.value.excelColumnLetter,
            'header': e.value.headerName,
            'type': e.value.valueType.name,
          },
        )
        .toList();
    final pack = DocumentPack(
      id: tpl.id,
      title: tpl.name,
      subtitle: 'Shared Table Template',
      category: 'Template',
      defaultSheetName: tpl.excelMapping.sheetName,
      aiHintContext: cols.map((c) => c['header']!).join(', '),
      columns: cols
          .map(
            (c) => ColumnRule(
              excelColumnLetter: c['col']!,
              headerName: c['header']!,
              valueType: ColumnValueType.values.firstWhere(
                (t) => t.name == c['type'],
                orElse: () => ColumnValueType.text,
              ),
            ),
          )
          .toList(),
    );
    return pack.toShareableLink();
  }

  static const List<DocumentPack> builtInPacks = [
    DocumentPack(
      id: 'PACK-GST-INVOICE',
      title: 'GST / Tax Invoice Scanner',
      subtitle: 'Vendor, Invoice No, Date, Subtotal, GST %, Total',
      category: 'Business',
      defaultSheetName: 'Invoices',
      aiHintContext: 'GST Tax Invoice: Vendor, Invoice No, Date, Subtotal, GST %, Total',
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Invoice No', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Vendor', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Date', valueType: ColumnValueType.date),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Subtotal', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'E', headerName: 'GST %', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'F', headerName: 'Total', valueType: ColumnValueType.number),
      ],
    ),
    DocumentPack(
      id: 'PACK-EXPENSE-TRACKER',
      title: 'Expense & Receipt Tracker',
      subtitle: 'Multi-currency receipts, category, merchant & amount',
      category: 'Finance',
      defaultSheetName: 'Expenses',
      aiHintContext: 'Expense Receipt: Date, Merchant, Category, Currency, Amount, Notes',
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Date', valueType: ColumnValueType.date),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Merchant', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Category', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Currency', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Amount', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'F', headerName: 'Notes', valueType: ColumnValueType.text),
      ],
    ),
    DocumentPack(
      id: 'PACK-ATTENDANCE-MARKS',
      title: 'Attendance & Marksheet',
      subtitle: 'Roll No, Name, Attendance / Marks, Grade',
      category: 'Education',
      defaultSheetName: 'Marksheet',
      aiHintContext: 'Student Register / Marksheet: Roll No, Name, Subject / Status, Marks, Grade',
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Roll No', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Student Name', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Status', valueType: ColumnValueType.yesNo),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Marks', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Grade', valueType: ColumnValueType.text),
      ],
    ),
    DocumentPack(
      id: 'PACK-BUSINESS-CARD',
      title: 'Business Card -> CRM',
      subtitle: 'Name, Company, Role, Phone, Email, City',
      category: 'CRM',
      defaultSheetName: 'Contacts',
      aiHintContext: 'Visiting / Business Card: Full Name, Company, Role, Phone, Email, City',
      defaultMode: ScanMode.document,
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Full Name', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Company', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Role', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Phone', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Email', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'F', headerName: 'City', valueType: ColumnValueType.text),
      ],
    ),
    DocumentPack(
      id: 'PACK-INVENTORY-STOCK',
      title: 'Inventory & Barcode Counter',
      subtitle: 'SKU / Barcode, Item, Qty, Unit Price, Stock Value',
      category: 'Retail',
      defaultSheetName: 'Inventory',
      aiHintContext: 'Inventory Stock Sheet: SKU / Barcode, Item Name, Qty, Unit Price, Stock Value',
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'SKU / Barcode', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Item Name', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Qty', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Unit Price', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Stock Value', valueType: ColumnValueType.number),
      ],
    ),
    DocumentPack(
      id: 'PACK-BOOKLET-QMARKS',
      title: 'Exam Booklet (Q1–Q5 + Total)',
      subtitle: 'Reg No, Name, Q1, Q2, Q3, Q4, Q5, Total',
      category: 'Education',
      defaultSheetName: 'Booklet_Marks',
      aiHintContext: 'Exam Answer Booklet: Reg No, Name, Q1, Q2, Q3, Q4, Q5, Total Marks',
      defaultMode: ScanMode.document,
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Reg No', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Student Name', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Q1', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Q2', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Q3', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'F', headerName: 'Total', valueType: ColumnValueType.number),
      ],
    ),
    DocumentPack(
      id: 'PACK-DELIVERY-POD',
      title: 'Delivery POD & Dispatch',
      subtitle: 'AWB / Order ID, Receiver, Phone, Pkgs, Status',
      category: 'Logistics',
      defaultSheetName: 'Deliveries',
      aiHintContext: 'Delivery Proof / Dispatch Slip: Order ID, Receiver, Phone, Packages, Status, Date',
      defaultMode: ScanMode.document,
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Order ID', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Receiver Name', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Phone', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Packages', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Status', valueType: ColumnValueType.yesNo),
        ColumnRule(excelColumnLetter: 'F', headerName: 'Date', valueType: ColumnValueType.date),
      ],
    ),
    DocumentPack(
      id: 'PACK-CLINIC-PATIENT',
      title: 'Clinic Patient Intake',
      subtitle: 'Patient ID, Name, Age, Phone, Fee, Visit Date',
      category: 'Healthcare',
      defaultSheetName: 'Patients',
      aiHintContext: 'Clinic Register / Patient Slip: Patient ID, Name, Age, Phone, Fee, Date',
      defaultMode: ScanMode.document,
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Patient ID', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Patient Name', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Age', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Phone', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Fee', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'F', headerName: 'Date', valueType: ColumnValueType.date),
      ],
    ),
    DocumentPack(
      id: 'PACK-EVENT-DONATION',
      title: 'Event & Donation Register',
      subtitle: 'Receipt No, Donor Name, Phone, Amount, Mode, Date',
      category: 'Events',
      defaultSheetName: 'Donations',
      aiHintContext: 'Event / Contribution Register: Receipt No, Name, Phone, Amount, Mode, Date',
      columns: [
        ColumnRule(excelColumnLetter: 'A', headerName: 'Receipt No', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'B', headerName: 'Name', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'C', headerName: 'Phone', valueType: ColumnValueType.idCode),
        ColumnRule(excelColumnLetter: 'D', headerName: 'Amount', valueType: ColumnValueType.number),
        ColumnRule(excelColumnLetter: 'E', headerName: 'Mode', valueType: ColumnValueType.text),
        ColumnRule(excelColumnLetter: 'F', headerName: 'Date', valueType: ColumnValueType.date),
      ],
    ),
  ];
}
