import 'scanning.dart';

/// Templates and Excel column mapping definitions.

class ColumnRule {
  final String excelColumnLetter;
  final String headerName;
  final ColumnValueType valueType;
  final bool uppercaseText;

  const ColumnRule({
    required this.excelColumnLetter,
    required this.headerName,
    required this.valueType,
    this.uppercaseText = false,
  });

  ColumnRule copyWith({
    String? excelColumnLetter,
    String? headerName,
    ColumnValueType? valueType,
    bool? uppercaseText,
  }) {
    return ColumnRule(
      excelColumnLetter: excelColumnLetter ?? this.excelColumnLetter,
      headerName: headerName ?? this.headerName,
      valueType: valueType ?? this.valueType,
      uppercaseText: uppercaseText ?? this.uppercaseText,
    );
  }

  Map<String, dynamic> toJson() => {
        'excelColumnLetter': excelColumnLetter,
        'headerName': headerName,
        'valueType': valueType.name,
        'uppercaseText': uppercaseText,
      };

  factory ColumnRule.fromJson(Map<String, dynamic> json) => ColumnRule(
        excelColumnLetter: json['excelColumnLetter'] as String,
        headerName: json['headerName'] as String,
        valueType: ColumnValueType.values.byName(
          _normalizeValueType((json['valueType'] as String?) ?? 'text'),
        ),
        uppercaseText: (json['uppercaseText'] as bool?) ?? false,
      );

  static String _normalizeValueType(String raw) {
    if (raw == 'registerNo') return 'idCode';
    if (raw == 'attendance') return 'yesNo';
    if (raw == 'grade') return 'text';
    return ColumnValueType.values.any((e) => e.name == raw) ? raw : 'text';
  }
}

class ExcelMapping {
  final String id;
  final String filePath;
  final String sheetName;
  final String keyColumn; // e.g. 'A'
  final String labelColumn; // e.g. 'B'
  final int headerRowIndex; // 0-based
  final Map<int, ColumnRule> detectedColumnToExcel;

  const ExcelMapping({
    required this.id,
    required this.filePath,
    required this.sheetName,
    this.keyColumn = 'A',
    this.labelColumn = 'B',
    this.headerRowIndex = 0,
    required this.detectedColumnToExcel,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'filePath': filePath,
        'sheetName': sheetName,
        'keyColumn': keyColumn,
        'labelColumn': labelColumn,
        'headerRowIndex': headerRowIndex,
        'detectedColumnToExcel': detectedColumnToExcel.map(
          (k, v) => MapEntry(k.toString(), v.toJson()),
        ),
      };

  factory ExcelMapping.fromJson(Map<String, dynamic> json) {
    final rawMap = json['detectedColumnToExcel'] as Map<String, dynamic>;
    return ExcelMapping(
      id: json['id'] as String,
      filePath: json['filePath'] as String,
      sheetName: json['sheetName'] as String,
      keyColumn: (json['keyColumn'] ?? json['registerNoColumn'] ?? 'A') as String,
      labelColumn:
          (json['labelColumn'] ?? json['studentNameColumn'] ?? 'B') as String,
      headerRowIndex: (json['headerRowIndex'] as int?) ?? 0,
      detectedColumnToExcel: rawMap.map(
        (k, v) => MapEntry(
          int.parse(k),
          ColumnRule.fromJson(v as Map<String, dynamic>),
        ),
      ),
    );
  }
}

class AreaTemplate {
  final String id;
  final String name;
  final String targetColumn;
  final ColumnValueType valueType;
  final NormalizedRect area;
  final DateTime createdAt;

  const AreaTemplate({
    required this.id,
    required this.name,
    required this.targetColumn,
    required this.valueType,
    required this.area,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'targetColumn': targetColumn,
        'valueType': valueType.name,
        'area': area.toJson(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory AreaTemplate.fromJson(Map<String, dynamic> json) => AreaTemplate(
        id: json['id'] as String,
        name: json['name'] as String,
        targetColumn: json['targetColumn'] as String,
        valueType: ColumnValueType.values.byName(
          ColumnRule._normalizeValueType((json['valueType'] as String?) ?? 'text'),
        ),
        area: NormalizedRect.fromJson(json['area'] as Map<String, dynamic>),
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}

class TableTemplate {
  final String id;
  final String name;
  final List<double> rowDividers; // normalized 0..1
  final List<double> colDividers; // normalized 0..1
  final ExcelMapping excelMapping;
  final DateTime createdAt;

  const TableTemplate({
    required this.id,
    required this.name,
    required this.rowDividers,
    required this.colDividers,
    required this.excelMapping,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'rowDividers': rowDividers,
        'colDividers': colDividers,
        'excelMapping': excelMapping.toJson(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory TableTemplate.fromJson(Map<String, dynamic> json) => TableTemplate(
        id: json['id'] as String,
        name: json['name'] as String,
        rowDividers: (json['rowDividers'] as List)
            .map((e) => (e as num).toDouble())
            .toList(),
        colDividers: (json['colDividers'] as List)
            .map((e) => (e as num).toDouble())
            .toList(),
        excelMapping: ExcelMapping.fromJson(
          json['excelMapping'] as Map<String, dynamic>,
        ),
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}
