// Academic entities: Subject, Exam, Student, Booklet, and InstitutionConfig.

class InstitutionConfig {
  final String id;
  final String name;
  final String code;
  final String address;
  final String department;
  final double defaultPassMark;
  final bool enableDualEntryForHighRisk;

  const InstitutionConfig({
    required this.id,
    required this.name,
    required this.code,
    required this.address,
    this.department = 'Computer Science',
    this.defaultPassMark = 40.0,
    this.enableDualEntryForHighRisk = true,
  });

  InstitutionConfig copyWith({
    String? id,
    String? name,
    String? code,
    String? address,
    String? department,
    double? defaultPassMark,
    bool? enableDualEntryForHighRisk,
  }) {
    return InstitutionConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      code: code ?? this.code,
      address: address ?? this.address,
      department: department ?? this.department,
      defaultPassMark: defaultPassMark ?? this.defaultPassMark,
      enableDualEntryForHighRisk:
          enableDualEntryForHighRisk ?? this.enableDualEntryForHighRisk,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'address': address,
        'department': department,
        'defaultPassMark': defaultPassMark,
        'enableDualEntryForHighRisk': enableDualEntryForHighRisk,
      };

  factory InstitutionConfig.fromJson(Map<String, dynamic> json) =>
      InstitutionConfig(
        id: json['id'] as String,
        name: json['name'] as String,
        code: json['code'] as String,
        address: json['address'] as String,
        department: (json['department'] as String?) ?? 'Computer Science',
        defaultPassMark: (json['defaultPassMark'] as num?)?.toDouble() ?? 40.0,
        enableDualEntryForHighRisk:
            (json['enableDualEntryForHighRisk'] as bool?) ?? true,
      );
}

class Subject {
  final String id;
  final String code;
  final String name;
  final int credits;
  final double maxMarks;
  final double passMarks;
  final int semester;
  final bool isHighRisk;

  const Subject({
    required this.id,
    required this.code,
    required this.name,
    this.credits = 4,
    this.maxMarks = 100,
    this.passMarks = 40,
    this.semester = 1,
    this.isHighRisk = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'credits': credits,
        'maxMarks': maxMarks,
        'passMarks': passMarks,
        'semester': semester,
        'isHighRisk': isHighRisk,
      };

  factory Subject.fromJson(Map<String, dynamic> json) => Subject(
        id: json['id'] as String,
        code: json['code'] as String,
        name: json['name'] as String,
        credits: (json['credits'] as int?) ?? 4,
        maxMarks: (json['maxMarks'] as num?)?.toDouble() ?? 100,
        passMarks: (json['passMarks'] as num?)?.toDouble() ?? 40,
        semester: (json['semester'] as int?) ?? 1,
        isHighRisk: (json['isHighRisk'] as bool?) ?? false,
      );
}

class Exam {
  final String id;
  final String name;
  final String academicYear;
  final DateTime examDate;
  final String examType; // Internal, End Semester, Practical

  const Exam({
    required this.id,
    required this.name,
    required this.academicYear,
    required this.examDate,
    this.examType = 'End Semester',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'academicYear': academicYear,
        'examDate': examDate.toIso8601String(),
        'examType': examType,
      };

  factory Exam.fromJson(Map<String, dynamic> json) => Exam(
        id: json['id'] as String,
        name: json['name'] as String,
        academicYear: json['academicYear'] as String,
        examDate: DateTime.parse(json['examDate'] as String),
        examType: (json['examType'] as String?) ?? 'End Semester',
      );
}

class Student {
  final String id;
  final String registerNumber;
  final String name;
  final String department;
  final int semester;
  final int? excelRowIndex;

  const Student({
    required this.id,
    required this.registerNumber,
    required this.name,
    required this.department,
    this.semester = 1,
    this.excelRowIndex,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'registerNumber': registerNumber,
        'name': name,
        'department': department,
        'semester': semester,
        'excelRowIndex': excelRowIndex,
      };

  factory Student.fromJson(Map<String, dynamic> json) => Student(
        id: json['id'] as String,
        registerNumber: json['registerNumber'] as String,
        name: json['name'] as String,
        department: json['department'] as String,
        semester: (json['semester'] as int?) ?? 1,
        excelRowIndex: json['excelRowIndex'] as int?,
      );
}

class Booklet {
  final String id;
  final String barcode;
  final String registerNumber;
  final String subjectId;
  final String examId;
  final List<double> questionWiseMarks;
  final double? writtenTotal;
  final bool isDuplicateScanned;

  const Booklet({
    required this.id,
    required this.barcode,
    required this.registerNumber,
    required this.subjectId,
    required this.examId,
    this.questionWiseMarks = const [],
    this.writtenTotal,
    this.isDuplicateScanned = false,
  });

  double get computedQuestionSum =>
      questionWiseMarks.fold(0.0, (sum, value) => sum + value);
}
