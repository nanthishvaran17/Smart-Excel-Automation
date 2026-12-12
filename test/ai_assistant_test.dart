import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/services/ai_assistant_service.dart';
import 'package:smart_mark_scan/domain/entities/academic.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/domain/entities/reports.dart';
import 'package:smart_mark_scan/domain/entities/scanning.dart';
import 'package:smart_mark_scan/presentation/screens/ai_assistant_sheet.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  test('AiAssistantService answers offline in English and Tamil with fallback',
      () async {
    final ai = AiAssistantService();
    const inst = InstitutionConfig(
      id: 'I1',
      name: 'Test College',
      code: 'TC-01',
      address: 'Chennai',
    );
    const analytics = ClassAnalytics(
      totalStudents: 2,
      appearedCount: 2,
      absentCount: 0,
      passCount: 1,
      failCount: 1,
      malpracticeCount: 0,
      withheldCount: 0,
      classAverage: 65.0,
      highestMark: 90.0,
      topperName: 'Divya',
      topperRegisterNumber: '24CS002',
      gradeDistribution: {'O': 1, 'RA': 1},
      scoreBuckets: [0, 1, 0, 0, 1],
    );
    const grace = GraceRule(id: 'G1', name: 'Rule');

    final replyEn = await ai.ask(
      prompt: 'Draft HOD approval note',
      mode: AiProviderMode.openAiChatGpt,
      apiKey: '', // Triggers offline fallback
      modelName: 'gpt-4o-mini',
      replyInTamil: false,
      institution: inst,
      session: null,
      results: const <ScanResult>[],
      analytics: analytics,
      studentSummaries: const <StudentResultSummary>[],
      graceRule: grace,
    );
    expect(replyEn.sourceTag, contains('Offline Fallback'));
    expect(replyEn.text, contains('HOD Approval Summary'));
    expect(replyEn.text, contains('Divya'));

    final replyTa = await ai.ask(
      prompt: 'Class summary',
      mode: AiProviderMode.offlineSmart,
      apiKey: null,
      modelName: 'on-device',
      replyInTamil: true,
      institution: inst,
      session: null,
      results: const <ScanResult>[],
      analytics: analytics,
      studentSummaries: const <StudentResultSummary>[],
      graceRule: grace,
    );
    expect(replyTa.text, contains('சராசரி'));
  });

  testWidgets('AiAssistantSheet renders and replies to quick prompt',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: SmartMarkScanApp(homeOverride: AiAssistantSheet()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('MarkGPT Exam Assistant'), findsOneWidget);
    await tester.tap(find.text('Class summary & topper'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.textContaining('MarkGPT Summary'), findsOneWidget);
  });
}
