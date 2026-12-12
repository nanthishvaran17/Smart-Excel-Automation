// Scanning entities: ScanMode, ColumnValueType, ScanSession, ScanResult,
// DigitConfidence, and NormalizedRect.

enum ScanMode {
  booklet,
  table,
  singleValue;

  String get label {
    switch (this) {
      case ScanMode.booklet:
        return 'Booklet';
      case ScanMode.table:
        return 'Table';
      case ScanMode.singleValue:
        return 'Single Value';
    }
  }
}

enum ColumnValueType {
  number,
  text,
  registerNo,
  date,
  attendance,
  grade;

  String get label {
    switch (this) {
      case ColumnValueType.number:
        return 'Number';
      case ColumnValueType.text:
        return 'Text';
      case ColumnValueType.registerNo:
        return 'Register No / ID';
      case ColumnValueType.date:
        return 'Date (DD-MM-YYYY)';
      case ColumnValueType.attendance:
        return 'Tick / Absent (P, AB)';
      case ColumnValueType.grade:
        return 'Grade (O..RA)';
    }
  }
}

enum MarkSpecialStatus {
  normal,
  absent,
  malpractice,
  withheld;

  String get code {
    switch (this) {
      case MarkSpecialStatus.normal:
        return '';
      case MarkSpecialStatus.absent:
        return 'AB';
      case MarkSpecialStatus.malpractice:
        return 'MP';
      case MarkSpecialStatus.withheld:
        return 'WH';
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

  static const defaultBookletBox = NormalizedRect(
    left: 0.14,
    top: 0.34,
    width: 0.72,
    height: 0.22,
  );

  static const defaultTableBox = NormalizedRect(
    left: 0.06,
    top: 0.16,
    width: 0.88,
    height: 0.62,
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
  final String subjectId;
  final String subjectName;
  final String examId;
  final String examName;
  final String excelFilePath;
  final String sheetName;
  final String targetColumn;
  final ColumnValueType valueType;
  final ScanMode mode;
  final int totalExpected;
  final int scannedCount;
  final String staffId;
  final String staffName;
  final bool isDualEntrySecondPass;
  final bool isSynced;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ScanSession({
    required this.id,
    required this.title,
    required this.subjectId,
    required this.subjectName,
    required this.examId,
    required this.examName,
    required this.excelFilePath,
    required this.sheetName,
    required this.targetColumn,
    required this.valueType,
    required this.mode,
    required this.totalExpected,
    required this.scannedCount,
    required this.staffId,
    required this.staffName,
    this.isDualEntrySecondPass = false,
    this.isSynced = false,
    required this.createdAt,
    required this.updatedAt,
  });

  double get progress =>
      totalExpected <= 0 ? 0 : (scannedCount / totalExpected).clamp(0.0, 1.0);

  int get pendingCount => (totalExpected - scannedCount).clamp(0, totalExpected);

  ScanSession copyWith({
    int? scannedCount,
    int? totalExpected,
    bool? isSynced,
    DateTime? updatedAt,
    String? sheetName,
    String? targetColumn,
    ColumnValueType? valueType,
    ScanMode? mode,
    String? excelFilePath,
  }) {
    return ScanSession(
      id: id,
      title: title,
      subjectId: subjectId,
      subjectName: subjectName,
      examId: examId,
      examName: examName,
      excelFilePath: excelFilePath ?? this.excelFilePath,
      sheetName: sheetName ?? this.sheetName,
      targetColumn: targetColumn ?? this.targetColumn,
      valueType: valueType ?? this.valueType,
      mode: mode ?? this.mode,
      totalExpected: totalExpected ?? this.totalExpected,
      scannedCount: scannedCount ?? this.scannedCount,
      staffId: staffId,
      staffName: staffName,
      isDualEntrySecondPass: isDualEntrySecondPass,
      isSynced: isSynced ?? this.isSynced,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class ScanResult {
  final String id;
  final String sessionId;
  final String registerNumber;
  final String studentName;
  final String? bookletBarcode;
  final String rawOcrText;
  final String confirmedValue;
  final ColumnValueType valueType;
  final MarkSpecialStatus specialStatus;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;
  final String croppedImagePath;
  final int? excelRowIndex;
  final String targetColumn;
  final List<double> questionWiseMarks;
  final double? questionSum;
  final bool hasTotalMismatch;
  final bool hasDualEntryMismatch;
  final String? dualEntryOtherValue;
  final bool isEncryptedProof;
  final DateTime scannedAt;

  const ScanResult({
    required this.id,
    required this.sessionId,
    required this.registerNumber,
    required this.studentName,
    this.bookletBarcode,
    required this.rawOcrText,
    required this.confirmedValue,
    required this.valueType,
    this.specialStatus = MarkSpecialStatus.normal,
    required this.digitConfidences,
    required this.overallConfidence,
    required this.croppedImagePath,
    this.excelRowIndex,
    required this.targetColumn,
    this.questionWiseMarks = const [],
    this.questionSum,
    this.hasTotalMismatch = false,
    this.hasDualEntryMismatch = false,
    this.dualEntryOtherValue,
    this.isEncryptedProof = true,
    required this.scannedAt,
  });

  double? get numericMark => double.tryParse(confirmedValue);

  bool get hasLowConfidenceDigits =>
      digitConfidences.any((d) => d.isLowConfidence);

  ScanResult copyWith({
    String? confirmedValue,
    MarkSpecialStatus? specialStatus,
    bool? hasDualEntryMismatch,
    String? dualEntryOtherValue,
    int? excelRowIndex,
    String? targetColumn,
  }) {
    return ScanResult(
      id: id,
      sessionId: sessionId,
      registerNumber: registerNumber,
      studentName: studentName,
      bookletBarcode: bookletBarcode,
      rawOcrText: rawOcrText,
      confirmedValue: confirmedValue ?? this.confirmedValue,
      valueType: valueType,
      specialStatus: specialStatus ?? this.specialStatus,
      digitConfidences: digitConfidences,
      overallConfidence: overallConfidence,
      croppedImagePath: croppedImagePath,
      excelRowIndex: excelRowIndex ?? this.excelRowIndex,
      targetColumn: targetColumn ?? this.targetColumn,
      questionWiseMarks: questionWiseMarks,
      questionSum: questionSum,
      hasTotalMismatch: hasTotalMismatch,
      hasDualEntryMismatch: hasDualEntryMismatch ?? this.hasDualEntryMismatch,
      dualEntryOtherValue: dualEntryOtherValue ?? this.dualEntryOtherValue,
      isEncryptedProof: isEncryptedProof,
      scannedAt: scannedAt,
    );
  }
}
