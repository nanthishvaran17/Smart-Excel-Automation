/// Universal scanning entities: ScanMode, ColumnValueType, ScanSession,
/// ScanResult, DigitConfidence, and NormalizedRect.

enum ScanMode {
  table,
  document,
  singleValue;

  String get label {
    switch (this) {
      case ScanMode.table:
        return 'Table';
      case ScanMode.document:
        return 'Form / Text';
      case ScanMode.singleValue:
        return 'Quick Cell';
    }
  }
}

enum ColumnValueType {
  text,
  number,
  date,
  idCode,
  yesNo;

  String get label {
    switch (this) {
      case ColumnValueType.text:
        return 'Text';
      case ColumnValueType.number:
        return 'Number / Amount';
      case ColumnValueType.date:
        return 'Date (DD-MM-YYYY)';
      case ColumnValueType.idCode:
        return 'ID / Code';
      case ColumnValueType.yesNo:
        return 'Yes / No';
    }
  }
}

class NormalizedRect {
  final double left;
  final double top;
  final double width;
  final double height;

  const NormalizedRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  static const defaultDocumentBox = NormalizedRect(
    left: 0.10,
    top: 0.24,
    width: 0.80,
    height: 0.44,
  );

  static const defaultTableBox = NormalizedRect(
    left: 0.06,
    top: 0.14,
    width: 0.88,
    height: 0.66,
  );

  NormalizedRect copyWith({
    double? left,
    double? top,
    double? width,
    double? height,
  }) {
    return NormalizedRect(
      left: left ?? this.left,
      top: top ?? this.top,
      width: width ?? this.width,
      height: height ?? this.height,
    );
  }

  Map<String, dynamic> toJson() => {
        'left': left,
        'top': top,
        'width': width,
        'height': height,
      };

  factory NormalizedRect.fromJson(Map<String, dynamic> json) => NormalizedRect(
        left: (json['left'] as num).toDouble(),
        top: (json['top'] as num).toDouble(),
        width: (json['width'] as num).toDouble(),
        height: (json['height'] as num).toDouble(),
      );
}

class DigitConfidence {
  final String character;
  final double confidence; // 0.0 to 1.0

  const DigitConfidence({
    required this.character,
    required this.confidence,
  });

  bool get isLowConfidence => confidence < 0.78;

  Map<String, dynamic> toJson() => {
        'character': character,
        'confidence': confidence,
      };

  factory DigitConfidence.fromJson(Map<String, dynamic> json) =>
      DigitConfidence(
        character: json['character'] as String,
        confidence: (json['confidence'] as num).toDouble(),
      );
}

class ScanSession {
  final String id;
  final String title;
  final String excelFilePath;
  final String sheetName;
  final String targetColumn;
  final String keyColumnLetter;
  final ColumnValueType valueType;
  final ScanMode mode;
  final int scannedCount;
  final String ownerId;
  final String ownerName;
  final bool isSynced;
  final bool isPinned;
  final String category;
  final DateTime? deletedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ScanSession({
    required this.id,
    required this.title,
    required this.excelFilePath,
    required this.sheetName,
    required this.targetColumn,
    this.keyColumnLetter = 'A',
    required this.valueType,
    required this.mode,
    required this.scannedCount,
    required this.ownerId,
    required this.ownerName,
    this.isSynced = false,
    this.isPinned = false,
    this.category = '',
    this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isTrashed => deletedAt != null;

  ScanSession copyWith({
    String? title,
    int? scannedCount,
    bool? isSynced,
    bool? isPinned,
    String? category,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    DateTime? updatedAt,
    String? sheetName,
    String? targetColumn,
    String? keyColumnLetter,
    ColumnValueType? valueType,
    ScanMode? mode,
    String? excelFilePath,
    String? ownerId,
    String? ownerName,
  }) {
    return ScanSession(
      id: id,
      title: title ?? this.title,
      excelFilePath: excelFilePath ?? this.excelFilePath,
      sheetName: sheetName ?? this.sheetName,
      targetColumn: targetColumn ?? this.targetColumn,
      keyColumnLetter: keyColumnLetter ?? this.keyColumnLetter,
      valueType: valueType ?? this.valueType,
      mode: mode ?? this.mode,
      scannedCount: scannedCount ?? this.scannedCount,
      ownerId: ownerId ?? this.ownerId,
      ownerName: ownerName ?? this.ownerName,
      isSynced: isSynced ?? this.isSynced,
      isPinned: isPinned ?? this.isPinned,
      category: category ?? this.category,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'excelFilePath': excelFilePath,
        'sheetName': sheetName,
        'targetColumn': targetColumn,
        'keyColumnLetter': keyColumnLetter,
        'valueType': valueType.name,
        'mode': mode.name,
        'scannedCount': scannedCount,
        'ownerId': ownerId,
        'ownerName': ownerName,
        'isSynced': isSynced,
        'isPinned': isPinned,
        'category': category,
        'deletedAt': deletedAt?.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory ScanSession.fromJson(Map<String, dynamic> json) {
    final modeName = json['mode'] as String?;
    final typeName = json['valueType'] as String?;
    final rawDeletedAt = json['deletedAt'] as String?;
    return ScanSession(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Quick Scan Sheet',
      excelFilePath: (json['excelFilePath'] as String?) ?? '',
      sheetName: (json['sheetName'] as String?) ?? 'Sheet1',
      targetColumn: (json['targetColumn'] as String?) ?? 'C',
      keyColumnLetter: (json['keyColumnLetter'] as String?) ?? 'A',
      valueType: ColumnValueType.values.firstWhere(
        (e) => e.name == typeName,
        orElse: () => ColumnValueType.text,
      ),
      mode: ScanMode.values.firstWhere(
        (e) => e.name == modeName,
        orElse: () => ScanMode.table,
      ),
      scannedCount: (json['scannedCount'] as num?)?.toInt() ?? 0,
      ownerId: (json['ownerId'] as String?) ?? 'USR-LOCAL-01',
      ownerName: (json['ownerName'] as String?) ?? 'Local User',
      isSynced: json['isSynced'] as bool? ?? false,
      isPinned: json['isPinned'] as bool? ?? false,
      category: (json['category'] as String?) ?? '',
      deletedAt: rawDeletedAt != null && rawDeletedAt.isNotEmpty
          ? DateTime.tryParse(rawDeletedAt)
          : null,
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

class ScanResult {
  final String id;
  final String sessionId;
  final String rowKey;
  final String rowLabel;
  final String? barcodeValue;
  final String rawOcrText;
  final String confirmedValue;
  final ColumnValueType valueType;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;
  final String croppedImagePath;
  final int? excelRowIndex;
  final String targetColumn;
  final Map<String, String> extraColumnValues;
  final bool isEncryptedProof;
  final DateTime scannedAt;

  const ScanResult({
    required this.id,
    required this.sessionId,
    required this.rowKey,
    required this.rowLabel,
    this.barcodeValue,
    required this.rawOcrText,
    required this.confirmedValue,
    required this.valueType,
    required this.digitConfidences,
    required this.overallConfidence,
    required this.croppedImagePath,
    this.excelRowIndex,
    required this.targetColumn,
    this.extraColumnValues = const {},
    this.isEncryptedProof = true,
    required this.scannedAt,
  });

  double? get numericValue => double.tryParse(confirmedValue);

  bool get hasLowConfidenceDigits =>
      digitConfidences.any((d) => d.isLowConfidence);

  ScanResult copyWith({
    String? rowKey,
    String? rowLabel,
    String? confirmedValue,
    int? excelRowIndex,
    String? targetColumn,
    Map<String, String>? extraColumnValues,
  }) {
    return ScanResult(
      id: id,
      sessionId: sessionId,
      rowKey: rowKey ?? this.rowKey,
      rowLabel: rowLabel ?? this.rowLabel,
      barcodeValue: barcodeValue,
      rawOcrText: rawOcrText,
      confirmedValue: confirmedValue ?? this.confirmedValue,
      valueType: valueType,
      digitConfidences: digitConfidences,
      overallConfidence: overallConfidence,
      croppedImagePath: croppedImagePath,
      excelRowIndex: excelRowIndex ?? this.excelRowIndex,
      targetColumn: targetColumn ?? this.targetColumn,
      extraColumnValues: extraColumnValues ?? this.extraColumnValues,
      isEncryptedProof: isEncryptedProof,
      scannedAt: scannedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'sessionId': sessionId,
        'rowKey': rowKey,
        'rowLabel': rowLabel,
        'barcodeValue': barcodeValue,
        'rawOcrText': rawOcrText,
        'confirmedValue': confirmedValue,
        'valueType': valueType.name,
        'digitConfidences': digitConfidences.map((d) => d.toJson()).toList(),
        'overallConfidence': overallConfidence,
        'croppedImagePath': croppedImagePath,
        'excelRowIndex': excelRowIndex,
        'targetColumn': targetColumn,
        'extraColumnValues': extraColumnValues,
        'isEncryptedProof': isEncryptedProof,
        'scannedAt': scannedAt.toIso8601String(),
      };

  factory ScanResult.fromJson(Map<String, dynamic> json) {
    final typeName = json['valueType'] as String?;
    final rawExtra = json['extraColumnValues'];
    return ScanResult(
      id: (json['id'] as String?) ?? '',
      sessionId: (json['sessionId'] as String?) ?? '',
      rowKey: (json['rowKey'] as String?) ?? '',
      rowLabel: (json['rowLabel'] as String?) ?? '',
      barcodeValue: json['barcodeValue'] as String?,
      rawOcrText: (json['rawOcrText'] as String?) ?? '',
      confirmedValue: (json['confirmedValue'] as String?) ?? '',
      valueType: ColumnValueType.values.firstWhere(
        (e) => e.name == typeName,
        orElse: () => ColumnValueType.text,
      ),
      digitConfidences: (json['digitConfidences'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DigitConfidence.fromJson)
          .toList(),
      overallConfidence:
          (json['overallConfidence'] as num?)?.toDouble() ?? 0.9,
      croppedImagePath: (json['croppedImagePath'] as String?) ?? '',
      excelRowIndex: (json['excelRowIndex'] as num?)?.toInt(),
      targetColumn: (json['targetColumn'] as String?) ?? 'C',
      extraColumnValues: rawExtra is Map
          ? rawExtra.map((k, v) => MapEntry(k.toString(), v.toString()))
          : const {},
      isEncryptedProof: json['isEncryptedProof'] as bool? ?? true,
      scannedAt: DateTime.tryParse((json['scannedAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
