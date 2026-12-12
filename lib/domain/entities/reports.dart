// Analytics, Student Result Summaries, Notifications & Cloud Sync Queue.

class ClassAnalytics {
  final int totalStudents;
  final int appearedCount;
  final int absentCount;
  final int passCount;
  final int failCount;
  final int malpracticeCount;
  final int withheldCount;
  final double classAverage;
  final double highestMark;
  final String topperName;
  final String topperRegisterNumber;
  final Map<String, int> gradeDistribution;
  final List<int> scoreBuckets; // 0-20, 21-40, 41-60, 61-80, 81-100

  const ClassAnalytics({
    required this.totalStudents,
    required this.appearedCount,
    required this.absentCount,
    required this.passCount,
    required this.failCount,
    required this.malpracticeCount,
    required this.withheldCount,
    required this.classAverage,
    required this.highestMark,
    required this.topperName,
    required this.topperRegisterNumber,
    required this.gradeDistribution,
    required this.scoreBuckets,
  });

  double get passPercentage =>
      appearedCount == 0 ? 0.0 : (passCount / appearedCount) * 100.0;
}

class SubjectGradeOutcome {
  final String subjectCode;
  final String subjectName;
  final int credits;
  final double rawMark;
  final double graceApplied;
  final double finalMark;
  final double maxMarks;
  final String gradeLetter;
  final int gradePoint;
  final bool isArrear;
  final bool isAbsent;

  const SubjectGradeOutcome({
    required this.subjectCode,
    required this.subjectName,
    required this.credits,
    required this.rawMark,
    required this.graceApplied,
    required this.finalMark,
    required this.maxMarks,
    required this.gradeLetter,
    required this.gradePoint,
    required this.isArrear,
    this.isAbsent = false,
  });
}

class StudentResultSummary {
  final String registerNumber;
  final String studentName;
  final List<SubjectGradeOutcome> subjects;
  final double sgpa;
  final double cgpa;
  final List<String> arrearSubjects;

  const StudentResultSummary({
    required this.registerNumber,
    required this.studentName,
    required this.subjects,
    required this.sgpa,
    required this.cgpa,
    required this.arrearSubjects,
  });

  bool get hasArrears => arrearSubjects.isNotEmpty;
}

class AppNotification {
  final String id;
  final String title;
  final String body;
  final String targetRole; // HOD, Exam Cell, All
  final bool isRead;
  final DateTime createdAt;

  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.targetRole,
    this.isRead = false,
    required this.createdAt,
  });

  AppNotification copyWith({bool? isRead}) => AppNotification(
        id: id,
        title: title,
        body: body,
        targetRole: targetRole,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt,
      );
}

enum CloudProviderType {
  googleDrive,
  oneDrive,
  localBundle;

  String get label {
    switch (this) {
      case CloudProviderType.googleDrive:
        return 'Google Drive';
      case CloudProviderType.oneDrive:
        return 'OneDrive';
      case CloudProviderType.localBundle:
        return 'Local Bundle';
    }
  }
}

class SyncQueueItem {
  final String id;
  final String payloadType; // session, result, proof_image, excel_file
  final String referenceId;
  final CloudProviderType provider;
  final bool isCompleted;
  final int retryCount;
  final String? lastError;
  final DateTime queuedAt;

  const SyncQueueItem({
    required this.id,
    required this.payloadType,
    required this.referenceId,
    required this.provider,
    this.isCompleted = false,
    this.retryCount = 0,
    this.lastError,
    required this.queuedAt,
  });
}
