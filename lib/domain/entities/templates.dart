import 'scanning.dart';

/// Templates and Excel mapping definitions.

class ColumnRule {
  final String excelColumnLetter;
  final String headerName;
  final ColumnValueType valueType;
  final double? minNumeric;
  final double? maxNumeric;
  final bool uppercaseText;

  const ColumnRule({
    required this.excelColumnLetter,
    required this.headerName,
    required this.valueType,
    this.minNumeric,
    this.maxNumeric,
    this.uppercaseText = true,
  });

  Map<String, dynamic> toJson() => {
        'excelColumnLetter': excelColumnLetter,
        'headerName': headerName,
        'valueType': valueType.name,
        'minNumeric': minNumeric,
        'maxNumeric': maxNumeric,
        'uppercaseText': uppercaseText,
      };

  factory ColumnRule.fromJson(Map<String, dynamic> json) => ColumnRule(
        excelColumnLetter: json['excelColumnLetter'] as String,
        headerName: json['headerName'] as String,
        valueType: ColumnValueType.values.byName(json['valueType'] as String),
        minNumeric: (json['minNumeric'] as num?)?.toDouble(),
        maxNumeric: (json['maxNumeric'] as num?)?.toDouble(),
        uppercaseText: (json['uppercaseText'] as bool?) ?? true,
      );
}

class ExcelMapping {
  final String id;
  final String filePath;
  final String sheetName;
  final String registerNoColumn; // e.g. 'A'
  final String studentNameColumn; // e.g. 'B'
  final int headerRowIndex; // 0-based
  final Map<int, ColumnRule> detectedColumnToExcel;

  const ExcelMapping({
    required this.id,
    required this.filePath,
    required this.sheetName,
    required this.registerNoColumn,
    required this.studentNameColumn,
    this.headerRowIndex = 0,
    required this.detectedColumnToExcel,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'filePath': filePath,
        'sheetName': sheetName,
        'registerNoColumn': registerNoColumn,
        'studentNameColumn': studentNameColumn,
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
      registerNoColumn: json['registerNoColumn'] as String,
      studentNameColumn: json['studentNameColumn'] as String,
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
  final String subjectCode;
  final String targetColumn;
  final ColumnValueType valueType;
  final NormalizedRect area;
  final double maxMarks;
  final DateTime createdAt;

  const AreaTemplate({
    required this.id,
    required this.name,
    required this.subjectCode,
    required this.targetColumn,
    required this.valueType,
    required this.area,
    this.maxMarks = 100,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'subjectCode': subjectCode,
        'targetColumn': targetColumn,
        'valueType': valueType.name,
        'area': area.toJson(),
        'maxMarks': maxMarks,
        'createdAt': createdAt.toIso8601String(),
      };

  factory AreaTemplate.fromJson(Map<String, dynamic> json) => AreaTemplate(
        id: json['id'] as String,
        name: json['name'] as String,
        subjectCode: json['subjectCode'] as String,
        targetColumn: json['targetColumn'] as String,
        valueType: ColumnValueType.values.byName(json['valueType'] as String),
        area: NormalizedRect.fromJson(json['area'] as Map<String, dynamic>),
        maxMarks: (json['maxMarks'] as num?)?.toDouble() ?? 100,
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
